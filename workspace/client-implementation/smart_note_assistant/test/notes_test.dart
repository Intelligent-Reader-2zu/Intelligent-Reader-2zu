import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:smart_note_assistant/ai_note_assist_api.dart';
import 'package:smart_note_assistant/auth_api.dart';
import 'package:smart_note_assistant/markdown_file_service.dart';
import 'package:smart_note_assistant/markdown_note.dart';
import 'package:smart_note_assistant/note_folder.dart';
import 'package:smart_note_assistant/note_sync_engine.dart';
import 'package:smart_note_assistant/notes_page.dart';
import 'package:smart_note_assistant/notes_repository.dart';

void main() {
  late Directory temporaryDirectory;
  late NotesRepository repository;
  late String databasePath;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp(
      'smart-note-notes-test-',
    );
    databasePath =
        '${temporaryDirectory.path}${Platform.pathSeparator}notes.db';
    repository = await NotesRepository.openAt(
      databasePath,
      ownerId: 'account-1',
      factory: databaseFactoryFfi,
    );
  });

  tearDown(() async {
    await repository.close();
    await temporaryDirectory.delete(recursive: true);
  });

  test('creates and updates a Markdown note in SQLite', () async {
    final created = await repository.saveNote(
      title: '  Reading notes  ',
      contentMarkdown: '# Chapter one\n\nSome **important** text.',
    );

    expect(
      created.id,
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ),
      ),
    );
    expect(created.title, 'Reading notes');
    expect(created.baseRevision, 0);
    expect(
      (await repository.listNotes()).single.contentMarkdown,
      '# Chapter one\n\nSome **important** text.',
    );

    final updated = await repository.saveNote(
      noteId: created.id,
      title: 'Updated notes',
      contentMarkdown: 'Revised Markdown.',
    );

    expect(updated.createdAt, created.createdAt);
    expect(updated.title, 'Updated notes');
    expect(updated.contentMarkdown, 'Revised Markdown.');
    expect((await repository.listNotes()).single.id, created.id);
  });

  test('soft-deletes notes and scopes records by account', () async {
    final note = await repository.saveNote(
      title: 'Private note',
      contentMarkdown: 'Only account one should see this.',
    );
    final otherAccount = await NotesRepository.openAt(
      databasePath,
      ownerId: 'account-2',
      factory: databaseFactoryFfi,
    );

    try {
      expect(await otherAccount.listNotes(), isEmpty);
      await repository.deleteNote(note.id);
      expect(await repository.listNotes(), isEmpty);
      expect(await otherAccount.listNotes(), isEmpty);
    } finally {
      await otherAccount.close();
    }
  });

  test(
    'organizes notes in account-scoped folders without changing sync state',
    () async {
      final note = await repository.saveNote(
        title: 'Folder note',
        contentMarkdown: 'Keep folder moves local.',
      );
      final pendingBeforeMove = await repository.pendingSyncOperations();
      final folder = await repository.createFolder('Reading');

      await repository.moveNoteToFolder(note.id, folderId: folder.id);

      expect((await repository.listNoteFolderIds())[note.id], folder.id);
      final pendingAfterMove = await repository.pendingSyncOperations();
      expect(
        pendingAfterMove
            .where((operation) => operation['type'] == 'note.upsert')
            .toList(),
        pendingBeforeMove,
      );
      expect(pendingAfterMove.map((operation) => operation['type']), [
        'note.upsert',
        'folder.upsert',
        'membership.set',
      ]);
      final unchanged = (await repository.listNotes()).single;
      expect(unchanged.syncState, note.syncState);
      expect(unchanged.baseRevision, note.baseRevision);

      final otherAccount = await NotesRepository.openAt(
        databasePath,
        ownerId: 'account-2',
        factory: databaseFactoryFfi,
      );
      try {
        expect(await otherAccount.listFolders(), isEmpty);
        expect(await otherAccount.listNoteFolderIds(), isEmpty);
      } finally {
        await otherAccount.close();
      }
    },
  );

  test('renames folders and prevents deleting a non-empty folder', () async {
    final note = await repository.saveNote(
      title: 'Assigned note',
      contentMarkdown: '',
    );
    final folder = await repository.createFolder('Drafts');
    await repository.moveNoteToFolder(note.id, folderId: folder.id);

    await expectLater(repository.deleteFolder(folder.id), throwsStateError);
    final renamed = await repository.renameFolder(folder.id, 'Final drafts');
    expect(renamed.name, 'Final drafts');
    expect((await repository.listFolders()).single.name, 'Final drafts');

    await repository.moveNoteToFolder(note.id);
    await repository.deleteFolder(folder.id);
    expect(await repository.listFolders(), isEmpty);
  });

  test(
    'persists nested folders and scopes sibling names independently',
    () async {
      final firstRoot = await repository.createFolder('Projects');
      final secondRoot = await repository.createFolder('Archive');
      final firstChild = await repository.createFolder(
        'Notes',
        parentFolderId: firstRoot.id,
      );
      final secondChild = await repository.createFolder(
        'Notes',
        parentFolderId: secondRoot.id,
      );

      expect(firstChild.parentFolderId, firstRoot.id);
      expect(secondChild.parentFolderId, secondRoot.id);
      await expectLater(
        repository.createFolder('notes', parentFolderId: firstRoot.id),
        throwsStateError,
      );
      await expectLater(
        repository.deleteFolder(firstRoot.id),
        throwsStateError,
      );

      final note = await repository.saveNote(
        title: 'Nested note',
        contentMarkdown: 'Keep the existing folder membership model.',
      );
      await repository.moveNoteToFolder(note.id, folderId: firstChild.id);
      expect((await repository.listNoteFolderIds())[note.id], firstChild.id);

      await repository.close();
      repository = await NotesRepository.openAt(
        databasePath,
        ownerId: 'account-1',
        factory: databaseFactoryFfi,
      );
      final restoredFolders = await repository.listFolders();
      expect(
        restoredFolders
            .singleWhere((folder) => folder.id == firstChild.id)
            .parentFolderId,
        firstRoot.id,
      );
      expect(
        restoredFolders
            .singleWhere((folder) => folder.id == secondChild.id)
            .parentFolderId,
        secondRoot.id,
      );
      expect((await repository.listNoteFolderIds())[note.id], firstChild.id);
    },
  );

  test(
    'queues folder and membership operations without altering note payloads',
    () async {
      final parent = await repository.createFolder('Projects');
      final child = await repository.createFolder(
        'Drafts',
        parentFolderId: parent.id,
      );
      await repository.renameFolder(child.id, 'Working drafts');
      final note = await repository.saveNote(
        title: 'Independent note',
        contentMarkdown: 'Folder metadata must not enter the note payload.',
      );
      final noteBeforeMove = note;

      await repository.moveNoteToFolder(note.id, folderId: child.id);
      final operations = await repository.pendingSyncOperations();

      expect(operations.map((operation) => operation['type']), [
        'folder.upsert',
        'folder.upsert',
        'folder.upsert',
        'note.upsert',
        'membership.set',
      ]);
      expect(operations[1]['parent_folder_id'], parent.id);
      expect(operations[2]['name'], 'Working drafts');
      expect(operations.last['note_id'], note.id);
      expect(operations.last['folder_id'], child.id);
      expect(
        operations
            .where((operation) => operation['type'] == 'note.upsert')
            .single['content_markdown'],
        noteBeforeMove.contentMarkdown,
      );
      final unchanged = (await repository.listNotes()).single;
      expect(unchanged.baseRevision, noteBeforeMove.baseRevision);
      expect(unchanged.syncState, noteBeforeMove.syncState);
    },
  );

  test(
    'applies remote folder and membership changes atomically with cursor',
    () async {
      final noteId = 'remote-note';
      const folderId = 'remote-folder';

      await repository.applySyncPage({
        'changes': [
          {
            'sequence': 1,
            'entity_type': 'folder',
            'entity_id': folderId,
            'action': 'upsert',
            'data': {
              'folder_id': folderId,
              'parent_folder_id': null,
              'name': 'Remote research',
              'updated_at': '2026-12-01T10:00:00Z',
            },
          },
          {
            'sequence': 2,
            'entity_type': 'membership',
            'entity_id': noteId,
            'action': 'upsert',
            'data': {
              'note_id': noteId,
              'folder_id': folderId,
              'updated_at': '2026-12-01T10:00:01Z',
            },
          },
        ],
        'next_cursor': 2,
        'has_more': false,
      });

      expect((await repository.listFolders()).single.name, 'Remote research');
      expect((await repository.listNoteFolderIds())[noteId], folderId);
      expect(await repository.readSyncCursor(), 2);

      await expectLater(
        repository.applySyncPage({
          'changes': [
            {
              'sequence': 3,
              'entity_type': 'folder',
              'entity_id': 'orphan-child',
              'action': 'upsert',
              'data': {
                'folder_id': 'orphan-child',
                'parent_folder_id': 'missing-parent',
                'name': 'Orphan',
                'updated_at': '2026-12-01T10:00:02Z',
              },
            },
          ],
          'next_cursor': 3,
          'has_more': false,
        }),
        throwsStateError,
      );
      expect(await repository.readSyncCursor(), 2);
      expect((await repository.listFolders()).map((folder) => folder.id), [
        folderId,
      ]);
    },
  );

  test('restores a folder rejected as non-empty by the server', () async {
    final folder = await repository.createFolder('Shared');
    final createOperation = (await repository.pendingSyncOperations()).single;
    await repository.recordSyncResult(createOperation, {
      'operation_id': createOperation['operation_id'],
      'status': 'applied',
      'revision': null,
      'replayed': false,
      'name': 'Shared',
      'updated_at': '2026-12-01T10:00:00Z',
    });

    await repository.deleteFolder(folder.id);
    final deleteOperation = (await repository.pendingSyncOperations()).single;
    await expectLater(
      repository.recordSyncResult(deleteOperation, {
        'operation_id': deleteOperation['operation_id'],
        'status': 'not_empty',
        'revision': null,
        'replayed': false,
        'folder': {
          'folder_id': folder.id,
          'parent_folder_id': null,
          'name': 'Shared',
          'updated_at': '2026-12-01T10:01:00Z',
        },
      }),
      throwsStateError,
    );

    expect((await repository.listFolders()).single.id, folder.id);
    expect(await repository.pendingSyncOperations(), isEmpty);
    expect(await repository.pendingMembershipNoteIds(), isEmpty);
  });

  test(
    'does not let an older folder response overwrite a newer rename',
    () async {
      final folder = await repository.createFolder('Offline name');
      await repository.renameFolder(folder.id, 'Latest name');
      final operations = await repository.pendingSyncOperations();

      await repository.recordSyncResult(operations[0], {
        'operation_id': operations[0]['operation_id'],
        'status': 'applied',
        'revision': null,
        'replayed': false,
        'name': 'Canonical old name',
        'updated_at': '2026-12-01T10:00:00Z',
      });

      expect((await repository.listFolders()).single.name, 'Latest name');
      await repository.recordSyncResult(operations[1], {
        'operation_id': operations[1]['operation_id'],
        'status': 'applied',
        'revision': null,
        'replayed': false,
        'name': 'Latest name',
        'updated_at': '2026-12-01T10:00:01Z',
      });
      expect((await repository.listFolders()).single.name, 'Latest name');
    },
  );

  test('rejects creating a child under another account folder', () async {
    final otherAccount = await NotesRepository.openAt(
      databasePath,
      ownerId: 'account-2',
      factory: databaseFactoryFfi,
    );
    final folder = await repository.createFolder('Private');
    try {
      await expectLater(
        otherAccount.createFolder('Not allowed', parentFolderId: folder.id),
        throwsStateError,
      );
      expect(await otherAccount.listFolders(), isEmpty);
    } finally {
      await otherAccount.close();
    }
  });

  test('upgrades pending version-one notes into the durable outbox', () async {
    final legacyPath =
        '${temporaryDirectory.path}${Platform.pathSeparator}legacy.db';
    final legacyDatabase = await databaseFactoryFfi.openDatabase(
      legacyPath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE notes (
              owner_id TEXT NOT NULL,
              note_id TEXT NOT NULL,
              title TEXT NOT NULL,
              content_markdown TEXT NOT NULL,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL,
              base_revision INTEGER NOT NULL DEFAULT 0,
              document_id TEXT,
              version_id TEXT,
              anchor_json TEXT,
              deleted_at TEXT,
              sync_state TEXT NOT NULL DEFAULT 'pending',
              PRIMARY KEY (owner_id, note_id)
            )
          ''');
          await db.insert('notes', {
            'owner_id': 'account-1',
            'note_id': 'legacy-note',
            'title': 'Legacy',
            'content_markdown': 'Keep this note',
            'created_at': '2026-11-26T10:00:00.000Z',
            'updated_at': '2026-11-26T10:00:00.000Z',
            'base_revision': 0,
            'sync_state': 'pending',
          });
        },
      ),
    );
    await legacyDatabase.close();

    final upgraded = await NotesRepository.openAt(
      legacyPath,
      ownerId: 'account-1',
      factory: databaseFactoryFfi,
    );
    try {
      final operations = await upgraded.pendingSyncOperations();

      expect(operations, hasLength(1));
      expect(operations.single['type'], 'note.upsert');
      expect(operations.single['note_id'], 'legacy-note');
      expect(operations.single['content_markdown'], 'Keep this note');
    } finally {
      await upgraded.close();
    }
  });

  test('upgrades version-two notes without changing sync metadata', () async {
    final legacyPath =
        '${temporaryDirectory.path}${Platform.pathSeparator}version-two.db';
    final legacyDatabase = await databaseFactoryFfi.openDatabase(
      legacyPath,
      options: OpenDatabaseOptions(
        version: 2,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE notes (
              owner_id TEXT NOT NULL,
              note_id TEXT NOT NULL,
              title TEXT NOT NULL,
              content_markdown TEXT NOT NULL,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL,
              base_revision INTEGER NOT NULL DEFAULT 0,
              document_id TEXT,
              version_id TEXT,
              anchor_json TEXT,
              deleted_at TEXT,
              sync_state TEXT NOT NULL DEFAULT 'pending',
              PRIMARY KEY (owner_id, note_id)
            )
          ''');
          await db.execute('''
            CREATE TABLE sync_outbox (
              operation_id TEXT PRIMARY KEY,
              owner_id TEXT NOT NULL,
              note_id TEXT NOT NULL,
              payload_json TEXT NOT NULL,
              created_at TEXT NOT NULL,
              blocked INTEGER NOT NULL DEFAULT 0,
              UNIQUE (owner_id, note_id)
            )
          ''');
          await db.execute('''
            CREATE TABLE sync_cursors (
              owner_id TEXT PRIMARY KEY,
              cursor INTEGER NOT NULL DEFAULT 0
            )
          ''');
          await db.execute('''
            CREATE TABLE sync_conflicts (
              owner_id TEXT NOT NULL,
              note_id TEXT NOT NULL,
              remote_payload_json TEXT,
              remote_revision INTEGER,
              remote_deleted INTEGER NOT NULL DEFAULT 0,
              reason TEXT NOT NULL,
              updated_at TEXT NOT NULL,
              PRIMARY KEY (owner_id, note_id)
            )
          ''');
          await db.insert('notes', {
            'owner_id': 'account-1',
            'note_id': 'version-two-note',
            'title': 'Keep through migration',
            'content_markdown': 'Existing content',
            'created_at': '2026-11-27T10:00:00.000Z',
            'updated_at': '2026-11-27T10:01:00.000Z',
            'base_revision': 4,
            'sync_state': 'conflict',
          });
          await db.insert('sync_outbox', {
            'operation_id': 'version-two-operation',
            'owner_id': 'account-1',
            'note_id': 'version-two-note',
            'payload_json': jsonEncode({'type': 'note.upsert'}),
            'created_at': '2026-11-27T10:01:00.000Z',
            'blocked': 1,
          });
          await db.insert('sync_cursors', {
            'owner_id': 'account-1',
            'cursor': 42,
          });
          await db.insert('sync_conflicts', {
            'owner_id': 'account-1',
            'note_id': 'version-two-note',
            'remote_payload_json': jsonEncode({'title': 'Remote'}),
            'remote_revision': 5,
            'remote_deleted': 0,
            'reason': 'remote_update',
            'updated_at': '2026-11-27T10:02:00.000Z',
          });
        },
      ),
    );
    await legacyDatabase.close();

    final upgraded = await NotesRepository.openAt(
      legacyPath,
      ownerId: 'account-1',
      factory: databaseFactoryFfi,
    );
    try {
      final note = (await upgraded.listNotes()).single;
      expect(note.id, 'version-two-note');
      expect(note.syncState, 'conflict');
      expect(note.baseRevision, 4);
      expect(await upgraded.readSyncCursor(), 42);
      expect(await upgraded.pendingSyncOperations(), isEmpty);
      expect(
        (await upgraded.conflictFor('version-two-note'))?['remote_payload'],
        {'title': 'Remote'},
      );
      expect(await upgraded.listFolders(), isEmpty);
    } finally {
      await upgraded.close();
    }
  });

  test(
    'version-three migration preserves folders, membership, and sync state',
    () async {
      final legacyPath =
          '${temporaryDirectory.path}${Platform.pathSeparator}version-three.db';
      final legacyDatabase = await databaseFactoryFfi.openDatabase(
        legacyPath,
        options: OpenDatabaseOptions(
          version: 3,
          onCreate: (db, version) async {
            await db.execute('''
            CREATE TABLE notes (
              owner_id TEXT NOT NULL,
              note_id TEXT NOT NULL,
              title TEXT NOT NULL,
              content_markdown TEXT NOT NULL,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL,
              base_revision INTEGER NOT NULL DEFAULT 0,
              document_id TEXT,
              version_id TEXT,
              anchor_json TEXT,
              deleted_at TEXT,
              sync_state TEXT NOT NULL DEFAULT 'pending',
              PRIMARY KEY (owner_id, note_id)
            )
          ''');
            await db.execute('''
            CREATE TABLE sync_outbox (
              operation_id TEXT PRIMARY KEY,
              owner_id TEXT NOT NULL,
              note_id TEXT NOT NULL,
              payload_json TEXT NOT NULL,
              created_at TEXT NOT NULL,
              blocked INTEGER NOT NULL DEFAULT 0,
              UNIQUE (owner_id, note_id)
            )
          ''');
            await db.execute('''
            CREATE TABLE sync_cursors (
              owner_id TEXT PRIMARY KEY,
              cursor INTEGER NOT NULL DEFAULT 0
            )
          ''');
            await db.execute('''
            CREATE TABLE sync_conflicts (
              owner_id TEXT NOT NULL,
              note_id TEXT NOT NULL,
              remote_payload_json TEXT,
              remote_revision INTEGER,
              remote_deleted INTEGER NOT NULL DEFAULT 0,
              reason TEXT NOT NULL,
              updated_at TEXT NOT NULL,
              PRIMARY KEY (owner_id, note_id)
            )
          ''');
            await db.execute('''
            CREATE TABLE note_folders (
              owner_id TEXT NOT NULL,
              folder_id TEXT NOT NULL,
              parent_folder_id TEXT,
              name TEXT NOT NULL,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL,
              PRIMARY KEY (owner_id, folder_id)
            )
          ''');
            await db.execute('''
            CREATE TABLE note_folder_memberships (
              owner_id TEXT NOT NULL,
              note_id TEXT NOT NULL,
              folder_id TEXT NOT NULL,
              PRIMARY KEY (owner_id, note_id)
            )
          ''');
            await db.insert('notes', {
              'owner_id': 'account-1',
              'note_id': 'kept-note',
              'title': 'Keep through v4',
              'content_markdown': 'Existing content',
              'created_at': '2026-11-28T10:00:00.000Z',
              'updated_at': '2026-11-28T10:01:00.000Z',
              'base_revision': 6,
              'sync_state': 'conflict',
            });
            await db.insert('note_folders', {
              'owner_id': 'account-1',
              'folder_id': 'kept-folder',
              'parent_folder_id': null,
              'name': 'Existing folder',
              'created_at': '2026-11-28T10:00:00.000Z',
              'updated_at': '2026-11-28T10:01:00.000Z',
            });
            await db.insert('note_folders', {
              'owner_id': 'account-1',
              'folder_id': 'kept-child-folder',
              'parent_folder_id': 'kept-folder',
              'name': 'Existing child folder',
              'created_at': '2026-11-28T10:02:00.000Z',
              'updated_at': '2026-11-28T10:02:00.000Z',
            });
            await db.insert('note_folder_memberships', {
              'owner_id': 'account-1',
              'note_id': 'kept-note',
              'folder_id': 'kept-child-folder',
            });
            await db.insert('sync_outbox', {
              'operation_id': 'kept-operation',
              'owner_id': 'account-1',
              'note_id': 'kept-note',
              'payload_json': jsonEncode({
                'operation_id': 'kept-operation',
                'type': 'note.upsert',
                'note_id': 'kept-note',
              }),
              'created_at': '2026-11-28T10:01:00.000Z',
              'blocked': 1,
            });
            await db.insert('sync_cursors', {
              'owner_id': 'account-1',
              'cursor': 68,
            });
            await db.insert('sync_conflicts', {
              'owner_id': 'account-1',
              'note_id': 'kept-note',
              'remote_payload_json': jsonEncode({'title': 'Remote'}),
              'remote_revision': 7,
              'remote_deleted': 0,
              'reason': 'remote_update',
              'updated_at': '2026-11-28T10:02:00.000Z',
            });
          },
        ),
      );
      await legacyDatabase.close();

      final upgraded = await NotesRepository.openAt(
        legacyPath,
        ownerId: 'account-1',
        factory: databaseFactoryFfi,
      );
      try {
        expect(
          (await upgraded.listFolders()).map((folder) => folder.name).toSet(),
          {'Existing folder', 'Existing child folder'},
        );
        expect(
          (await upgraded.listNoteFolderIds())['kept-note'],
          'kept-child-folder',
        );
        expect((await upgraded.listNotes()).single.baseRevision, 6);
        expect(await upgraded.readSyncCursor(), 68);
        final operations = await upgraded.pendingSyncOperations();
        expect(operations.map((operation) => operation['type']), [
          'folder.upsert',
          'folder.upsert',
          'membership.set',
        ]);
        expect(operations[0]['folder_id'], 'kept-folder');
        expect(operations[1]['folder_id'], 'kept-child-folder');
        expect(operations[1]['parent_folder_id'], 'kept-folder');
        expect(operations[2]['note_id'], 'kept-note');
        expect(operations[2]['folder_id'], 'kept-child-folder');
        expect((await upgraded.conflictFor('kept-note'))?['remote_payload'], {
          'title': 'Remote',
        });
        final verificationDb = await databaseFactoryFfi.openDatabase(
          legacyPath,
          options: OpenDatabaseOptions(version: 4),
        );
        try {
          final preservedOutbox = await verificationDb.query(
            'sync_outbox',
            where: 'operation_id = ?',
            whereArgs: ['kept-operation'],
          );
          expect(preservedOutbox.single['blocked'], 1);
        } finally {
          await verificationDb.close();
        }
      } finally {
        await upgraded.close();
      }
    },
  );

  test('pushes notes and stores the accepted server revision', () async {
    final note = await repository.saveNote(
      title: 'Sync me',
      contentMarkdown: '# Offline first',
    );
    final tokenStore = MemoryAuthTokenStore()
      ..write(const AuthTokens(access: 'access', refresh: 'refresh'));
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer access');
      if (request.method == 'GET') {
        expect(request.url.path, '/api/v1/sync/pull/');
        return http.Response(
          jsonEncode({'changes': [], 'next_cursor': 0, 'has_more': false}),
          200,
        );
      }
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/sync/push/');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final operation = (body['operations'] as List).single;
      expect(operation['title'], 'Sync me');
      expect(operation['content_format'], 'markdown');
      expect(operation['base_revision'], 0);
      expect(operation['document_id'], isNull);
      return http.Response(
        jsonEncode({
          'results': [
            {
              'operation_id': operation['operation_id'],
              'status': 'applied',
              'revision': 1,
              'replayed': false,
            },
          ],
        }),
        200,
      );
    });
    final api = AuthApi(
      client: client,
      tokenStore: tokenStore,
      baseUrl: 'http://api.test',
    );

    await NoteSyncEngine(repository: repository, authApi: api).sync();

    final syncedNote = (await repository.listNotes()).single;
    expect(syncedNote.id, note.id);
    expect(syncedNote.baseRevision, 1);
    expect(syncedNote.syncState, 'synced');
    expect(await repository.pendingSyncOperations(), isEmpty);
    api.close();
  });

  test(
    'pushes folder and membership operations through the shared sync API',
    () async {
      final folder = await repository.createFolder('Study');
      final note = await repository.saveNote(
        title: 'Folder sync',
        contentMarkdown: 'Keep content and membership independent.',
      );
      await repository.moveNoteToFolder(note.id, folderId: folder.id);
      expect(await repository.pendingMembershipNoteIds(), {note.id});
      final tokenStore = MemoryAuthTokenStore()
        ..write(const AuthTokens(access: 'access', refresh: 'refresh'));
      final client = MockClient((request) async {
        if (request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final operations = (body['operations'] as List).cast<Map>();
          expect(operations.map((operation) => operation['type']), [
            'folder.upsert',
            'note.upsert',
            'membership.set',
          ]);
          expect(operations.last['note_id'], note.id);
          expect(operations.last['folder_id'], folder.id);
          return http.Response(
            jsonEncode({
              'results': [
                for (final operation in operations)
                  {
                    'operation_id': operation['operation_id'],
                    'status': 'applied',
                    'revision': operation['type'] == 'note.upsert' ? 1 : null,
                    'name': operation['type'] == 'folder.upsert'
                        ? 'Study'
                        : null,
                    'updated_at': '2026-12-01T10:00:00Z',
                    'replayed': false,
                  },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({'changes': [], 'next_cursor': 0, 'has_more': false}),
          200,
        );
      });
      final api = AuthApi(
        client: client,
        tokenStore: tokenStore,
        baseUrl: 'http://api.test',
      );

      await NoteSyncEngine(repository: repository, authApi: api).sync();

      expect(await repository.pendingSyncOperations(), isEmpty);
      expect(await repository.pendingMembershipNoteIds(), isEmpty);
      expect((await repository.listNotes()).single.syncState, 'synced');
      expect((await repository.listNoteFolderIds())[note.id], folder.id);
      api.close();
    },
  );

  test(
    'preserves local content and saves a remote snapshot on conflict',
    () async {
      final localNote = await repository.saveNote(
        title: 'Local title',
        contentMarkdown: 'Local version',
      );
      final tokenStore = MemoryAuthTokenStore()
        ..write(const AuthTokens(access: 'access', refresh: 'refresh'));
      final client = MockClient((request) async {
        if (request.url.path == '/api/v1/sync/push/') {
          final operation =
              ((jsonDecode(request.body) as Map<String, dynamic>)['operations']
                      as List)
                  .single;
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'operation_id': operation['operation_id'],
                  'status': 'conflict',
                  'revision': 2,
                  'replayed': false,
                },
              ],
            }),
            200,
          );
        }
        expect(request.url.path, '/api/v1/sync/pull/');
        return http.Response(
          jsonEncode({
            'changes': [
              {
                'sequence': 3,
                'entity_type': 'note',
                'entity_id': localNote.id,
                'action': 'upsert',
                'data': {
                  'note_id': localNote.id,
                  'title': 'Remote title',
                  'document_id': null,
                  'version_id': null,
                  'content_format': 'markdown',
                  'content_markdown': 'Remote version',
                  'anchor': null,
                  'revision': 2,
                  'client_updated_at': '2026-11-26T11:00:00Z',
                  'updated_at': '2026-11-26T11:00:00Z',
                },
              },
            ],
            'next_cursor': 3,
            'has_more': false,
          }),
          200,
        );
      });
      final api = AuthApi(
        client: client,
        tokenStore: tokenStore,
        baseUrl: 'http://api.test',
      );

      await NoteSyncEngine(repository: repository, authApi: api).sync();

      final retained = (await repository.listNotes()).single;
      final conflict = await repository.conflictFor(localNote.id);
      expect(retained.title, 'Local title');
      expect(retained.contentMarkdown, 'Local version');
      expect(retained.syncState, 'conflict');
      expect(conflict?['remote_payload'], isA<Map>());
      expect(
        (conflict?['remote_payload'] as Map)['content_markdown'],
        'Remote version',
      );
      expect(await repository.pendingSyncOperations(), isEmpty);
      expect(await repository.readSyncCursor(), 3);

      final resolved = await repository.resolveConflictKeepLocal(localNote.id);
      expect(resolved?.syncState, 'pending');
      expect(resolved?.baseRevision, 2);
      final retry = await repository.pendingSyncOperations();
      expect(retry.single['content_markdown'], 'Local version');
      expect(retry.single['base_revision'], 2);
      api.close();
    },
  );

  test(
    'keeps folder assignment when retaining a note deleted remotely',
    () async {
      final folder = await repository.createFolder('Keep with note');
      final note = await repository.saveNote(
        title: 'Local conflict',
        contentMarkdown: 'Preserve this note and its folder.',
      );
      await repository.moveNoteToFolder(note.id, folderId: folder.id);

      await repository.applySyncPage({
        'changes': [
          {
            'sequence': 1,
            'entity_type': 'membership',
            'entity_id': note.id,
            'action': 'delete',
            'data': {'entity_type': 'membership', 'entity_id': note.id},
          },
          {
            'sequence': 2,
            'entity_type': 'note',
            'entity_id': note.id,
            'action': 'delete',
            'data': {'entity_type': 'note', 'entity_id': note.id},
          },
        ],
        'next_cursor': 2,
        'has_more': false,
      });

      expect((await repository.listNotes()).single.syncState, 'conflict');
      expect((await repository.listNoteFolderIds())[note.id], folder.id);
      final replacement = await repository.resolveConflictKeepLocal(note.id);
      expect(replacement, isNotNull);
      expect(replacement!.id, isNot(note.id));
      expect((await repository.listNoteFolderIds())[replacement.id], folder.id);
      final membershipOperations = (await repository.pendingSyncOperations())
          .where((operation) => operation['type'] == 'membership.set');
      expect(membershipOperations.single['note_id'], replacement.id);
      expect(membershipOperations.single['folder_id'], folder.id);
    },
  );

  testWidgets('creates a note from the editor and returns to the list', (
    tester,
  ) async {
    final notesStore = _MemoryNotesStore();
    await tester.pumpWidget(
      MaterialApp(
        home: NotesPage(ownerId: 'account-1', repository: notesStore),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('create-note')));
    await tester.pumpAndSettle();

    expect(find.text('新笔记尚未保存'), findsOneWidget);
    expect(find.text('保存笔记'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('note-title')), 'Study');
    await tester.enterText(
      find.byKey(const ValueKey('note-markdown')),
      '# Markdown body',
    );
    expect(find.text('草稿未保存'), findsOneWidget);
    expect(await notesStore.listNotes(), isEmpty);
    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();

    expect(find.text('Study'), findsOneWidget);
    expect(find.text('已保存到本机'), findsOneWidget);
    expect(find.text('仅本机'), findsOneWidget);
    expect(
      (await notesStore.listNotes()).single.contentMarkdown,
      '# Markdown body',
    );
  });

  testWidgets(
    'previews AI suggestions and saves only after user confirmation',
    (tester) async {
      final notesStore = _MemoryNotesStore();
      final authApi = AuthApi(
        client: MockClient((request) async {
          expect(request.url.host, 'spring.test');
          expect(request.url.path, '/api/v1/ai/notes/summary/');
          expect(jsonDecode(request.body), {
            'title': 'Research',
            'contentMarkdown': '# Existing source',
          });
          return http.Response(
            jsonEncode({
              'summary': 'A concise research summary.',
              'keywords': ['study', 'design'],
            }),
            200,
          );
        }),
        tokenStore: _TestAuthTokenStore(),
        baseUrl: 'http://django.test',
      );
      final aiApi = AiNoteAssistApi(
        authApi: authApi,
        baseUrl: 'http://spring.test',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: NotesPage(
            ownerId: 'account-1',
            repository: notesStore,
            aiAssistApi: aiApi,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('create-note')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('note-title')),
        'Research',
      );
      await tester.enterText(
        find.byKey(const ValueKey('note-markdown')),
        '# Existing source',
      );

      await tester.tap(find.byTooltip('生成 AI 摘要'));
      await tester.pumpAndSettle();

      expect(find.text('A concise research summary.'), findsOneWidget);
      expect(find.text('study'), findsOneWidget);
      expect(await notesStore.listNotes(), isEmpty);

      await tester.tap(find.text('插入笔记'));
      await tester.pumpAndSettle();
      final editedMarkdown = tester
          .widget<TextField>(find.byKey(const ValueKey('note-markdown')))
          .controller!
          .text;
      expect(editedMarkdown, contains('## 摘要'));
      expect(editedMarkdown, contains('**关键词：** study、design'));
      expect(editedMarkdown, contains('# Existing source'));
      expect(await notesStore.listNotes(), isEmpty);

      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      expect(
        (await notesStore.listNotes()).single.contentMarkdown,
        editedMarkdown,
      );
      authApi.close();
    },
  );

  testWidgets(
    'previews an Agent edit, applies it to the editor, and saves through the repository',
    (tester) async {
      final notesStore = _MemoryNotesStore();
      final authApi = AuthApi(
        client: MockClient((request) async {
          expect(request.url.path, '/api/v1/ai/notes/edit/');
          expect(jsonDecode(request.body), {
            'title': 'Research',
            'contentMarkdown': '# Existing source',
            'instruction': 'Fix heading levels and title',
          });
          return http.Response(
            jsonEncode({
              'title': 'Research notes',
              'contentMarkdown': '## Research\n\nEdited body',
            }),
            200,
          );
        }),
        tokenStore: _TestAuthTokenStore(),
        baseUrl: 'http://django.test',
      );
      final aiApi = AiNoteAssistApi(
        authApi: authApi,
        baseUrl: 'http://spring.test',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: NotesPage(
            ownerId: 'account-1',
            repository: notesStore,
            aiAssistApi: aiApi,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('create-note')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('note-title')),
        'Research',
      );
      await tester.enterText(
        find.byKey(const ValueKey('note-markdown')),
        '# Existing source',
      );

      await tester.tap(find.byTooltip('AI 修改笔记'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('ai-edit-instruction')),
        'Fix heading levels and title',
      );
      await tester.tap(find.text('生成预览'));
      await tester.pumpAndSettle();

      expect(find.text('AI 修改预览'), findsOneWidget);
      expect(find.text('新标题：Research notes'), findsOneWidget);
      expect(find.text('应用到编辑器'), findsOneWidget);
      expect(await notesStore.listNotes(), isEmpty);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('note-markdown')))
            .controller!
            .text,
        '# Existing source',
      );

      await tester.tap(find.text('应用到编辑器'));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('note-title')))
            .controller!
            .text,
        'Research notes',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('note-markdown')))
            .controller!
            .text,
        '## Research\n\nEdited body',
      );
      expect(await notesStore.listNotes(), isEmpty);

      await tester.tap(find.byTooltip('撤销 AI 修改'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('note-title')))
            .controller!
            .text,
        'Research',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('note-markdown')))
            .controller!
            .text,
        '# Existing source',
      );
      expect(await notesStore.listNotes(), isEmpty);

      await tester.tap(find.byTooltip('AI 修改笔记'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('ai-edit-instruction')),
        'Fix heading levels and title',
      );
      await tester.tap(find.text('生成预览'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用到编辑器'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      final saved = (await notesStore.listNotes()).single;
      expect(saved.title, 'Research notes');
      expect(saved.contentMarkdown, '## Research\n\nEdited body');
      authApi.close();
    },
  );

  testWidgets('shows folder moves as pending for synced notes', (tester) async {
    final notesStore = _MemoryNotesStore();
    final note = await notesStore.saveNote(
      title: 'Already synced',
      contentMarkdown: 'Only its folder is changing.',
    );
    notesStore.markSynced(note);
    final folder = await notesStore.createFolder('New folder');
    await notesStore.moveNoteToFolder(note.id, folderId: folder.id);

    await tester.pumpWidget(
      MaterialApp(
        home: NotesPage(ownerId: 'account-1', repository: notesStore),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('待同步'), findsOneWidget);
    expect((await notesStore.listNotes()).single.syncState, 'synced');
  });

  testWidgets('switches the editor to Markdown preview', (tester) async {
    final notesStore = _MemoryNotesStore();
    await tester.pumpWidget(
      MaterialApp(
        home: NotesPage(ownerId: 'account-1', repository: notesStore),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('create-note')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('note-title')), 'Preview');
    await tester.enterText(
      find.byKey(const ValueKey('note-markdown')),
      '# Preview heading',
    );
    await tester.tap(find.text('预览'));
    await tester.pumpAndSettle();

    expect(find.byType(Markdown), findsOneWidget);
  });

  testWidgets('creates a folder, moves notes, and creates notes within it', (
    tester,
  ) async {
    final notesStore = _MemoryNotesStore();
    final first = await notesStore.saveNote(
      title: 'First note',
      contentMarkdown: 'First body',
    );
    await notesStore.saveNote(
      title: 'Second note',
      contentMarkdown: 'Second body',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: NotesPage(ownerId: 'account-1', repository: notesStore),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('新建文件夹').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('folder-name-input')),
      'Reading',
    );
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    final folder = notesStore._folders.values.single;

    await tester.tap(find.byKey(const ValueKey('folder-filter-all')));
    await tester.pumpAndSettle();
    final firstNoteCard = find.byKey(ValueKey('note-${first.id}'));
    await tester.tap(
      find.descendant(of: firstNoteCard, matching: find.byTooltip('移动到文件夹')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is PopupMenuItem<String> && widget.value == folder.id,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(ValueKey('folder-${folder.id}')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('current-note-folder')))
          .data,
      'Reading',
    );
    expect(find.text('1 条笔记'), findsOneWidget);
    expect(find.text('First note'), findsOneWidget);
    expect(find.text('Second note'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('create-note')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('note-title')),
      'In folder',
    );
    await tester.enterText(
      find.byKey(const ValueKey('note-markdown')),
      'Folder body',
    );
    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();

    expect(find.text('In folder'), findsOneWidget);
    expect(notesStore._noteFolderIds['memory-2'], folder.id);
    expect(notesStore._noteFolderIds[first.id], folder.id);
  });

  testWidgets('keeps desktop deletion behind a confirmation menu', (
    tester,
  ) async {
    final store = _MemoryNotesStore();
    await store.saveNote(title: 'Keep this note', contentMarkdown: 'Body');
    await tester.pumpWidget(
      MaterialApp(
        home: NotesPage(ownerId: 'account-1', repository: store),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('删除笔记'), findsNothing);
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除笔记'));
    await tester.pumpAndSettle();
    expect(find.text('删除笔记？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect((await store.listNotes()).single.title, 'Keep this note');
  });

  testWidgets('opens folder filtering from the mobile app bar', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final notesStore = _MemoryNotesStore();
    final filedNote = await notesStore.saveNote(
      title: 'Filed note',
      contentMarkdown: 'In a folder',
    );
    await notesStore.saveNote(
      title: 'Unfiled note',
      contentMarkdown: 'No folder',
    );
    final folder = await notesStore.createFolder('Reading');
    await notesStore.moveNoteToFolder(filedNote.id, folderId: folder.id);

    await tester.pumpWidget(
      MaterialApp(
        home: NotesPage(ownerId: 'account-1', repository: notesStore),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('folder-filter-open')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('folder-filter-open')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('folder-${folder.id}')), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('folder-${folder.id}')));
    await tester.pumpAndSettle();

    expect(find.text('Filed note'), findsOneWidget);
    expect(find.text('Unfiled note'), findsNothing);
  });

  testWidgets('creates a child folder and new notes inside it', (tester) async {
    final notesStore = _MemoryNotesStore();
    await tester.pumpWidget(
      MaterialApp(
        home: NotesPage(ownerId: 'account-1', repository: notesStore),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('新建文件夹').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('folder-name-input')),
      'Projects',
    );
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    final parent = notesStore._folders.values.single;

    await tester.tap(find.byTooltip('文件夹操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('在此新建子文件夹'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('folder-name-input')),
      'Drafts',
    );
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    final child = notesStore._folders.values.singleWhere(
      (folder) => folder.parentFolderId == parent.id,
    );

    expect(find.byKey(ValueKey('folder-${child.id}')), findsOneWidget);
    expect(find.text('Projects / Drafts'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('create-note')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('note-title')),
      'Draft note',
    );
    await tester.enterText(
      find.byKey(const ValueKey('note-markdown')),
      'Nested folder content',
    );
    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();

    final note = notesStore._notes.values.single;
    expect(notesStore._noteFolderIds[note.id], child.id);
  });

  testWidgets('parent folder filtering includes descendants only', (
    tester,
  ) async {
    final notesStore = _MemoryNotesStore();
    final parent = await notesStore.createFolder('Projects');
    final child = await notesStore.createFolder(
      'Drafts',
      parentFolderId: parent.id,
    );
    final other = await notesStore.createFolder('Archive');
    final parentNote = await notesStore.saveNote(
      title: 'Parent note',
      contentMarkdown: '',
    );
    final childNote = await notesStore.saveNote(
      title: 'Child note',
      contentMarkdown: '',
    );
    await notesStore.saveNote(title: 'Other note', contentMarkdown: '');
    await notesStore.moveNoteToFolder(parentNote.id, folderId: parent.id);
    await notesStore.moveNoteToFolder(childNote.id, folderId: child.id);
    await notesStore.moveNoteToFolder('memory-2', folderId: other.id);

    await tester.pumpWidget(
      MaterialApp(
        home: NotesPage(ownerId: 'account-1', repository: notesStore),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('folder-${child.id}')), findsNothing);

    await tester.tap(find.byKey(ValueKey('folder-expand-${parent.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('folder-${child.id}')), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('folder-${parent.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Parent note'), findsOneWidget);
    expect(find.text('Child note'), findsOneWidget);
    expect(find.text('Other note'), findsNothing);

    await tester.tap(find.byKey(ValueKey('folder-${child.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Child note'), findsOneWidget);
    expect(find.text('Parent note'), findsNothing);
  });

  testWidgets('searches title and body within the selected folder', (
    tester,
  ) async {
    final notesStore = _MemoryNotesStore();
    final alpha = await notesStore.saveNote(
      title: 'Project Alpha',
      contentMarkdown: '# Mercury finding',
    );
    await notesStore.saveNote(
      title: 'Project Beta',
      contentMarkdown: 'The Venus result',
    );
    final folder = await notesStore.createFolder('Research');
    await notesStore.moveNoteToFolder(alpha.id, folderId: folder.id);

    await tester.pumpWidget(
      MaterialApp(
        home: NotesPage(ownerId: 'account-1', repository: notesStore),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('note-search')), 'Venus');
    await tester.pumpAndSettle();
    expect(find.text('Project Beta'), findsOneWidget);
    expect(find.text('Project Alpha'), findsNothing);

    await tester.tap(find.byKey(ValueKey('folder-${folder.id}')));
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的笔记'), findsOneWidget);
    expect(find.text('Project Beta'), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('note-search')),
      'mercury',
    );
    await tester.pumpAndSettle();
    expect(find.text('Project Alpha'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('note-search')),
      'project',
    );
    await tester.pumpAndSettle();
    expect(find.text('Project Alpha'), findsOneWidget);
    expect(find.text('Project Beta'), findsNothing);
  });

  testWidgets('sorts notes by update time and title', (tester) async {
    final notesStore = _MemoryNotesStore();
    final newest = await notesStore.saveNote(
      title: 'Zulu latest',
      contentMarkdown: 'Newest note',
    );
    final oldest = await notesStore.saveNote(
      title: 'Alpha earlier',
      contentMarkdown: 'Earlier note',
    );
    notesStore._notes[newest.id] = MarkdownNote(
      id: newest.id,
      title: newest.title,
      contentMarkdown: newest.contentMarkdown,
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 3),
      baseRevision: 0,
    );
    notesStore._notes[oldest.id] = MarkdownNote(
      id: oldest.id,
      title: oldest.title,
      contentMarkdown: oldest.contentMarkdown,
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 2),
      baseRevision: 0,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: NotesPage(ownerId: 'account-1', repository: notesStore),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(find.byKey(ValueKey('note-${newest.id}'))).dy,
      lessThan(tester.getTopLeft(find.byKey(ValueKey('note-${oldest.id}'))).dy),
    );

    await tester.tap(find.byKey(const ValueKey('note-sort-order')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最早更新').last);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byKey(ValueKey('note-${oldest.id}'))).dy,
      lessThan(tester.getTopLeft(find.byKey(ValueKey('note-${newest.id}'))).dy),
    );

    await tester.tap(find.byKey(const ValueKey('note-sort-order')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('标题 A-Z').last);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byKey(ValueKey('note-${oldest.id}'))).dy,
      lessThan(tester.getTopLeft(find.byKey(ValueKey('note-${newest.id}'))).dy),
    );

    await tester.tap(find.byKey(const ValueKey('note-sort-order')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('标题 Z-A').last);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byKey(ValueKey('note-${newest.id}'))).dy,
      lessThan(tester.getTopLeft(find.byKey(ValueKey('note-${oldest.id}'))).dy),
    );
  });

  testWidgets('shows a Markdown-clean summary, update time, and sync state', (
    tester,
  ) async {
    final notesStore = _MemoryNotesStore();
    final note = await notesStore.saveNote(
      title: 'Summary',
      contentMarkdown: '# Heading\n\nA **bold** [link](https://example.test)',
    );
    notesStore._notes[note.id] = MarkdownNote(
      id: note.id,
      title: note.title,
      contentMarkdown: note.contentMarkdown,
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 2, 3, 4),
      baseRevision: 0,
      syncState: 'pending',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: NotesPage(ownerId: 'account-1', repository: notesStore),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Heading A bold link'), findsOneWidget);
    expect(find.textContaining('https://example.test'), findsNothing);
    expect(find.textContaining('更新于 '), findsOneWidget);
    expect(find.text('待同步'), findsOneWidget);
    expect(
      (await notesStore.listNotes()).single.contentMarkdown,
      '# Heading\n\nA **bold** [link](https://example.test)',
    );
  });

  testWidgets(
    'imports Markdown into the selected folder without rewriting it',
    (tester) async {
      final notesStore = _MemoryNotesStore();
      final folder = await notesStore.createFolder('Research');
      final fileService = _FakeMarkdownFileService(
        importFile: const MarkdownImportFile(
          fileName: 'Research Notes.MD',
          contents: '# Findings\r\n\r\nKeep **Markdown** unchanged.\r\n',
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: NotesPage(
            ownerId: 'account-1',
            repository: notesStore,
            markdownFileService: fileService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ValueKey('folder-${folder.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('import-markdown')));
      await tester.pumpAndSettle();

      final imported = (await notesStore.listNotes()).single;
      expect(imported.title, 'Research Notes');
      expect(
        imported.contentMarkdown,
        '# Findings\r\n\r\nKeep **Markdown** unchanged.\r\n',
      );
      expect(notesStore._noteFolderIds[imported.id], folder.id);
      expect(find.text('Research Notes'), findsOneWidget);
    },
  );

  testWidgets('exports the original Markdown with a Windows-safe filename', (
    tester,
  ) async {
    final notesStore = _MemoryNotesStore();
    await notesStore.saveNote(
      title: 'Plan: Q4/Review?',
      contentMarkdown: '# Plan\r\n\r\nDo not transform this **source**.\r\n',
    );
    final fileService = _FakeMarkdownFileService();
    await tester.pumpWidget(
      MaterialApp(
        home: NotesPage(
          ownerId: 'account-1',
          repository: notesStore,
          markdownFileService: fileService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出 Markdown'));
    await tester.pumpAndSettle();

    expect(fileService.savedName, 'Plan_ Q4_Review_.md');
    expect(
      fileService.savedContents,
      '# Plan\r\n\r\nDo not transform this **source**.\r\n',
    );
  });
}

class _FakeMarkdownFileService implements MarkdownFileService {
  _FakeMarkdownFileService({this.importFile});

  final MarkdownImportFile? importFile;
  String? savedName;
  String? savedContents;

  @override
  Future<MarkdownImportFile?> pickMarkdownFile() async => importFile;

  @override
  Future<bool> saveMarkdownFile({
    required String suggestedName,
    required String contents,
    Rect? sharePositionOrigin,
  }) async {
    savedName = suggestedName;
    savedContents = contents;
    return true;
  }
}

class _TestAuthTokenStore implements AuthTokenStore {
  @override
  Future<void> clear() async {}

  @override
  Future<AuthTokens?> read() async =>
      const AuthTokens(access: 'test-access', refresh: 'test-refresh');

  @override
  Future<void> write(AuthTokens tokens) async {}
}

class _MemoryNotesStore implements NotesStore, FolderSyncStatusStore {
  final Map<String, MarkdownNote> _notes = {};
  final Map<String, NoteFolder> _folders = {};
  final Map<String, String> _noteFolderIds = {};
  final Set<String> _pendingMembershipNoteIds = {};
  int _nextId = 0;

  @override
  Future<NoteFolder> createFolder(String name, {String? parentFolderId}) async {
    final folder = NoteFolder(
      id: 'folder-${_folders.length}',
      name: name.trim(),
      parentFolderId: parentFolderId,
    );
    _folders[folder.id] = folder;
    return folder;
  }

  @override
  Future<void> deleteFolder(String folderId) async {
    if (_noteFolderIds.containsValue(folderId) ||
        _folders.values.any((folder) => folder.parentFolderId == folderId)) {
      throw StateError('只能删除空文件夹。');
    }
    _folders.remove(folderId);
  }

  @override
  Future<void> close() async {}

  @override
  Future<void> deleteNote(String noteId) async {
    _notes.remove(noteId);
    _noteFolderIds.remove(noteId);
  }

  @override
  Future<List<NoteFolder>> listFolders() async {
    return _folders.values.toList(growable: false);
  }

  @override
  Future<Set<String>> pendingMembershipNoteIds() async {
    return Set.of(_pendingMembershipNoteIds);
  }

  @override
  Future<Map<String, String>> listNoteFolderIds() async {
    return Map.of(_noteFolderIds);
  }

  @override
  Future<List<MarkdownNote>> listNotes() async {
    return _notes.values.toList(growable: false);
  }

  @override
  Future<void> moveNoteToFolder(String noteId, {String? folderId}) async {
    if (!_notes.containsKey(noteId)) {
      throw StateError('找不到要移动的笔记。');
    }
    _pendingMembershipNoteIds.add(noteId);
    if (folderId == null) {
      _noteFolderIds.remove(noteId);
      return;
    }
    if (!_folders.containsKey(folderId)) {
      throw StateError('目标文件夹不存在。');
    }
    _noteFolderIds[noteId] = folderId;
  }

  @override
  Future<NoteFolder> renameFolder(String folderId, String name) async {
    final existing = _folders[folderId];
    if (existing == null) {
      throw StateError('找不到要重命名的文件夹。');
    }
    final renamed = NoteFolder(
      id: folderId,
      name: name.trim(),
      parentFolderId: existing.parentFolderId,
    );
    _folders[folderId] = renamed;
    return renamed;
  }

  @override
  Future<MarkdownNote> saveNote({
    String? noteId,
    required String title,
    required String contentMarkdown,
  }) async {
    final previous = noteId == null ? null : _notes[noteId];
    final now = DateTime.now().toUtc();
    final note = MarkdownNote(
      id: noteId ?? 'memory-${_nextId++}',
      title: title.trim(),
      contentMarkdown: contentMarkdown,
      createdAt: previous?.createdAt ?? now,
      updatedAt: now,
      baseRevision: previous?.baseRevision ?? 0,
    );
    _notes[note.id] = note;
    return note;
  }

  void markSynced(MarkdownNote note) {
    _notes[note.id] = MarkdownNote(
      id: note.id,
      title: note.title,
      contentMarkdown: note.contentMarkdown,
      createdAt: note.createdAt,
      updatedAt: note.updatedAt,
      baseRevision: 1,
      syncState: 'synced',
    );
  }
}
