import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'markdown_note.dart';
import 'note_folder.dart';

abstract interface class NotesStore {
  Future<List<MarkdownNote>> listNotes();

  Future<List<NoteFolder>> listFolders();

  Future<Map<String, String>> listNoteFolderIds();

  Future<NoteFolder> createFolder(String name, {String? parentFolderId});

  Future<NoteFolder> renameFolder(String folderId, String name);

  Future<void> deleteFolder(String folderId);

  Future<void> moveNoteToFolder(String noteId, {String? folderId});

  Future<MarkdownNote> saveNote({
    String? noteId,
    required String title,
    required String contentMarkdown,
  });

  Future<void> deleteNote(String noteId);

  Future<void> close();
}

abstract interface class FolderSyncStatusStore {
  Future<Set<String>> pendingMembershipNoteIds();
}

class NotesRepository implements NotesStore, FolderSyncStatusStore {
  NotesRepository._(this._database, this.ownerId);

  final Database _database;
  final String ownerId;

  static Future<NotesRepository> openDefault({required String ownerId}) async {
    final supportDirectory = await getApplicationSupportDirectory();
    final databaseDirectory = Directory(
      p.join(supportDirectory.path, 'smart_note_assistant'),
    );
    await databaseDirectory.create(recursive: true);
    return openAt(p.join(databaseDirectory.path, 'notes.db'), ownerId: ownerId);
  }

  static Future<NotesRepository> openAt(
    String path, {
    required String ownerId,
    DatabaseFactory? factory,
  }) async {
    if (ownerId.isEmpty) {
      throw ArgumentError.value(ownerId, 'ownerId', 'must not be empty');
    }
    final dbFactory = factory ?? databaseFactory;
    final database = await dbFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 4,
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
            CREATE INDEX notes_owner_active_updated_idx
            ON notes (owner_id, deleted_at, updated_at)
          ''');
          await _createSyncTables(db);
          await _createFolderTables(db);
          await _createFolderSyncTable(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await _createSyncTables(db);
            final rows = await db.query(
              'notes',
              where: "sync_state IN ('pending', 'pending_delete')",
            );
            for (final row in rows) {
              await _queueLegacyRow(db, row);
            }
          }
          if (oldVersion < 3) {
            await _createFolderTables(db);
          }
          if (oldVersion < 4) {
            await _createFolderSyncTable(db);
            await _queueLegacyFolderData(db);
          }
        },
      ),
    );
    return NotesRepository._(database, ownerId);
  }

  @override
  Future<List<MarkdownNote>> listNotes() async {
    final rows = await _database.query(
      'notes',
      where: 'owner_id = ? AND (deleted_at IS NULL OR sync_state = ?)',
      whereArgs: [ownerId, 'conflict'],
      orderBy: 'updated_at DESC',
    );
    return rows.map(MarkdownNote.fromMap).toList(growable: false);
  }

  @override
  Future<List<NoteFolder>> listFolders() async {
    final rows = await _database.query(
      'note_folders',
      where: 'owner_id = ?',
      whereArgs: [ownerId],
      orderBy: 'name COLLATE NOCASE ASC',
    );
    return rows.map(NoteFolder.fromMap).toList(growable: false);
  }

  @override
  Future<Map<String, String>> listNoteFolderIds() async {
    final rows = await _database.query(
      'note_folder_memberships',
      columns: ['note_id', 'folder_id'],
      where: 'owner_id = ?',
      whereArgs: [ownerId],
    );
    return {
      for (final row in rows)
        row['note_id']! as String: row['folder_id']! as String,
    };
  }

  @override
  Future<NoteFolder> createFolder(String name, {String? parentFolderId}) async {
    final normalizedName = _normalizeFolderName(name);
    return _database.transaction((transaction) async {
      if (parentFolderId != null) {
        final parent = await transaction.query(
          'note_folders',
          columns: ['folder_id'],
          where: 'owner_id = ? AND folder_id = ?',
          whereArgs: [ownerId, parentFolderId],
          limit: 1,
        );
        if (parent.isEmpty) {
          throw StateError('上级文件夹不存在。');
        }
      }
      await _ensureFolderNameAvailable(
        normalizedName,
        parentFolderId: parentFolderId,
        executor: transaction,
      );
      final folder = NoteFolder(
        id: _newUuid(),
        name: normalizedName,
        parentFolderId: parentFolderId,
      );
      final now = DateTime.now().toUtc().toIso8601String();
      await transaction.insert('note_folders', {
        'owner_id': ownerId,
        'folder_id': folder.id,
        'parent_folder_id': folder.parentFolderId,
        'name': folder.name,
        'created_at': now,
        'updated_at': now,
      });
      await _queueFolderOperation(transaction, 'folder.upsert', folder.id, {
        'folder_id': folder.id,
        'name': folder.name,
        'parent_folder_id': folder.parentFolderId,
      });
      return folder;
    });
  }

  @override
  Future<NoteFolder> renameFolder(String folderId, String name) async {
    final normalizedName = _normalizeFolderName(name);
    return _database.transaction((transaction) async {
      final folders = await transaction.query(
        'note_folders',
        where: 'owner_id = ? AND folder_id = ?',
        whereArgs: [ownerId, folderId],
        limit: 1,
      );
      if (folders.isEmpty) {
        throw StateError('找不到要重命名的文件夹。');
      }
      final current = NoteFolder.fromMap(folders.single);
      await _ensureFolderNameAvailable(
        normalizedName,
        parentFolderId: current.parentFolderId,
        excludeFolderId: folderId,
        executor: transaction,
      );
      await transaction.update(
        'note_folders',
        {
          'name': normalizedName,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'owner_id = ? AND folder_id = ?',
        whereArgs: [ownerId, folderId],
      );
      await _queueFolderOperation(transaction, 'folder.upsert', folderId, {
        'folder_id': folderId,
        'name': normalizedName,
        'parent_folder_id': current.parentFolderId,
      });
      return NoteFolder(
        id: current.id,
        name: normalizedName,
        parentFolderId: current.parentFolderId,
      );
    });
  }

  @override
  Future<void> deleteFolder(String folderId) async {
    await _database.transaction((transaction) async {
      final folders = await transaction.query(
        'note_folders',
        columns: ['folder_id'],
        where: 'owner_id = ? AND folder_id = ?',
        whereArgs: [ownerId, folderId],
        limit: 1,
      );
      if (folders.isEmpty) {
        return;
      }
      final children = await transaction.query(
        'note_folders',
        columns: ['folder_id'],
        where: 'owner_id = ? AND parent_folder_id = ?',
        whereArgs: [ownerId, folderId],
        limit: 1,
      );
      final assignedNotes = await transaction.rawQuery(
        '''
        SELECT m.note_id
        FROM note_folder_memberships AS m
        INNER JOIN notes AS n
          ON n.owner_id = m.owner_id AND n.note_id = m.note_id
        WHERE m.owner_id = ? AND m.folder_id = ?
          AND (n.deleted_at IS NULL OR n.sync_state = ?)
        LIMIT 1
        ''',
        [ownerId, folderId, 'conflict'],
      );
      if (children.isNotEmpty || assignedNotes.isNotEmpty) {
        throw StateError('只能删除空文件夹。');
      }
      await transaction.delete(
        'note_folder_memberships',
        where: 'owner_id = ? AND folder_id = ?',
        whereArgs: [ownerId, folderId],
      );
      await _queueFolderOperation(transaction, 'folder.delete', folderId, {
        'entity_id': folderId,
      });
      await transaction.delete(
        'note_folders',
        where: 'owner_id = ? AND folder_id = ?',
        whereArgs: [ownerId, folderId],
      );
    });
  }

  @override
  Future<void> moveNoteToFolder(String noteId, {String? folderId}) async {
    await _database.transaction((transaction) async {
      final note = await _findNoteRow(noteId, executor: transaction);
      if (note == null ||
          (note['deleted_at'] != null && note['sync_state'] != 'conflict')) {
        throw StateError('找不到要移动的笔记。');
      }
      final currentMembership = await transaction.query(
        'note_folder_memberships',
        columns: ['folder_id'],
        where: 'owner_id = ? AND note_id = ?',
        whereArgs: [ownerId, noteId],
        limit: 1,
      );
      final currentFolderId = currentMembership.isEmpty
          ? null
          : currentMembership.single['folder_id']! as String;
      if (currentFolderId == folderId) {
        return;
      }
      if (folderId != null) {
        final folders = await transaction.query(
          'note_folders',
          columns: ['folder_id'],
          where: 'owner_id = ? AND folder_id = ?',
          whereArgs: [ownerId, folderId],
          limit: 1,
        );
        if (folders.isEmpty) {
          throw StateError('目标文件夹不存在。');
        }
        await transaction.insert('note_folder_memberships', {
          'owner_id': ownerId,
          'note_id': noteId,
          'folder_id': folderId,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      } else {
        await transaction.delete(
          'note_folder_memberships',
          where: 'owner_id = ? AND note_id = ?',
          whereArgs: [ownerId, noteId],
        );
      }
      await _queueFolderOperation(transaction, 'membership.set', noteId, {
        'note_id': noteId,
        'folder_id': folderId,
      });
    });
  }

  @override
  Future<MarkdownNote> saveNote({
    String? noteId,
    required String title,
    required String contentMarkdown,
  }) async {
    final normalizedTitle = title.trim();
    if (normalizedTitle.isEmpty) {
      throw ArgumentError.value(title, 'title', 'must not be empty');
    }

    final id = noteId ?? _newUuid();
    final previous = await _findNoteRow(id);
    final now = DateTime.now().toUtc();
    final row = <String, Object?>{
      'owner_id': ownerId,
      'note_id': id,
      'title': normalizedTitle,
      'content_markdown': contentMarkdown,
      'created_at': previous?['created_at'] ?? now.toIso8601String(),
      'updated_at': now.toIso8601String(),
      'base_revision': previous?['base_revision'] ?? 0,
      'document_id': previous?['document_id'],
      'version_id': previous?['version_id'],
      'anchor_json': previous?['anchor_json'],
      'deleted_at': null,
      'sync_state': previous?['sync_state'] == 'conflict'
          ? 'conflict'
          : 'pending',
    };

    await _database.transaction((transaction) async {
      await transaction.insert(
        'notes',
        row,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      if (row['sync_state'] != 'conflict') {
        await _queueRow(transaction, row);
      }
    });
    return MarkdownNote.fromMap(row);
  }

  @override
  Future<void> deleteNote(String noteId) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await _database.transaction((transaction) async {
      final row = await _findNoteRow(noteId, executor: transaction);
      if (row == null || row['deleted_at'] != null) {
        return;
      }
      final isConflict = row['sync_state'] == 'conflict';
      await transaction.update(
        'notes',
        {
          'deleted_at': now,
          'updated_at': now,
          'sync_state': isConflict ? 'conflict' : 'pending_delete',
        },
        where: 'owner_id = ? AND note_id = ?',
        whereArgs: [ownerId, noteId],
      );
      if (!isConflict) {
        await _queueRow(transaction, {
          ...row,
          'deleted_at': now,
          'updated_at': now,
          'sync_state': 'pending_delete',
        });
      }
    });
  }

  Future<Map<String, Object?>?> _findNoteRow(
    String noteId, {
    DatabaseExecutor? executor,
  }) async {
    final rows = await (executor ?? _database).query(
      'notes',
      where: 'owner_id = ? AND note_id = ?',
      whereArgs: [ownerId, noteId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> _ensureFolderNameAvailable(
    String name, {
    required String? parentFolderId,
    String? excludeFolderId,
    required DatabaseExecutor executor,
  }) async {
    final parentCondition = parentFolderId == null
        ? 'parent_folder_id IS NULL'
        : 'parent_folder_id = ?';
    final whereArgs = parentFolderId == null
        ? <Object?>[ownerId, name]
        : <Object?>[ownerId, parentFolderId, name];
    final rows = await executor.query(
      'note_folders',
      columns: ['folder_id'],
      where: 'owner_id = ? AND $parentCondition AND name = ? COLLATE NOCASE',
      whereArgs: whereArgs,
    );
    if (rows.any((row) => row['folder_id'] != excludeFolderId)) {
      throw StateError('已经有同名文件夹了。');
    }
  }

  static String _normalizeFolderName(String name) {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) {
      throw ArgumentError.value(name, 'name', '文件夹名称不能为空。');
    }
    if (normalizedName.length > 80) {
      throw ArgumentError.value(name, 'name', '文件夹名称不能超过 80 个字符。');
    }
    return normalizedName;
  }

  Future<void> _deleteNoteFolderMembership(
    DatabaseExecutor executor,
    String noteId,
  ) async {
    await executor.delete(
      'note_folder_memberships',
      where: 'owner_id = ? AND note_id = ?',
      whereArgs: [ownerId, noteId],
    );
  }

  Future<void> _transferNoteFolderMembership(
    DatabaseExecutor executor,
    String fromNoteId,
    String toNoteId,
  ) async {
    await executor.delete(
      'folder_sync_outbox',
      where: 'owner_id = ? AND entity_type = ? AND entity_id = ?',
      whereArgs: [ownerId, 'membership', fromNoteId],
    );
    final rows = await executor.query(
      'note_folder_memberships',
      columns: ['folder_id'],
      where: 'owner_id = ? AND note_id = ?',
      whereArgs: [ownerId, fromNoteId],
      limit: 1,
    );
    if (rows.isEmpty) {
      return;
    }
    await executor.delete(
      'note_folder_memberships',
      where: 'owner_id = ? AND note_id = ?',
      whereArgs: [ownerId, fromNoteId],
    );
    await executor.insert('note_folder_memberships', {
      'owner_id': ownerId,
      'note_id': toNoteId,
      'folder_id': rows.single['folder_id'],
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await _queueFolderOperation(executor, 'membership.set', toNoteId, {
      'note_id': toNoteId,
      'folder_id': rows.single['folder_id']! as String,
    });
  }

  Future<List<Map<String, Object?>>> pendingSyncOperations({
    int limit = 100,
  }) async {
    final noteRows = await _database.rawQuery(
      '''
      SELECT rowid AS queue_order, *
      FROM sync_outbox
      WHERE owner_id = ? AND blocked = 0
      ORDER BY created_at ASC, rowid ASC
      LIMIT ?
      ''',
      [ownerId, limit],
    );
    final folderRows = await _database.rawQuery(
      '''
      SELECT rowid AS queue_order, *
      FROM folder_sync_outbox
      WHERE owner_id = ? AND blocked = 0
      ORDER BY created_at ASC, rowid ASC
      LIMIT ?
      ''',
      [ownerId, limit],
    );
    final combinedRows =
        [
          for (final row in noteRows) {...row, 'queue_source': 0},
          for (final row in folderRows) {...row, 'queue_source': 1},
        ]..sort((left, right) {
          final timestampOrder = (left['created_at']! as String).compareTo(
            right['created_at']! as String,
          );
          if (timestampOrder != 0) {
            return timestampOrder;
          }
          final sourceOrder = (left['queue_source']! as int).compareTo(
            right['queue_source']! as int,
          );
          if (sourceOrder != 0) {
            return sourceOrder;
          }
          return (left['queue_order']! as int).compareTo(
            right['queue_order']! as int,
          );
        });
    return combinedRows
        .take(limit)
        .map((row) {
          final payload = jsonDecode(row['payload_json']! as String);
          return Map<String, Object?>.from(payload as Map);
        })
        .toList(growable: false);
  }

  @override
  Future<Set<String>> pendingMembershipNoteIds() async {
    final rows = await _database.query(
      'folder_sync_outbox',
      columns: ['entity_id'],
      where: "owner_id = ? AND entity_type = 'membership' AND blocked = 0",
      whereArgs: [ownerId],
    );
    return rows.map((row) => row['entity_id']! as String).toSet();
  }

  Future<void> recordSyncResult(
    Map<String, Object?> operation,
    Map<String, Object?> result,
  ) async {
    final operationId = operation['operation_id']! as String;
    final status = result['status']! as String;
    String? metadataError;
    await _database.transaction((transaction) async {
      final folderOutboxRows = await transaction.query(
        'folder_sync_outbox',
        where: 'owner_id = ? AND operation_id = ?',
        whereArgs: [ownerId, operationId],
        limit: 1,
      );
      if (folderOutboxRows.isNotEmpty) {
        metadataError = await _recordFolderSyncResult(
          transaction,
          operation,
          result,
        );
        return;
      }

      final outboxRows = await transaction.query(
        'sync_outbox',
        where: 'owner_id = ? AND operation_id = ?',
        whereArgs: [ownerId, operationId],
        limit: 1,
      );
      if (outboxRows.isEmpty) {
        return;
      }

      final noteId =
          (operation['note_id'] ?? operation['entity_id'])! as String;
      final note = await _findNoteRow(noteId, executor: transaction);
      final isDelete = operation['type'] == 'note.delete';
      final succeeded = isDelete
          ? status == 'deleted' || status == 'already_deleted'
          : status == 'applied';
      if (!succeeded) {
        if (status != 'conflict' &&
            status != 'document_deleted' &&
            status != 'deleted') {
          throw StateError('Unexpected sync result: $status');
        }
        await transaction.update(
          'sync_outbox',
          {'blocked': 1},
          where: 'owner_id = ? AND operation_id = ?',
          whereArgs: [ownerId, operationId],
        );
        if (note != null) {
          await transaction.update(
            'notes',
            {'sync_state': 'conflict'},
            where: 'owner_id = ? AND note_id = ?',
            whereArgs: [ownerId, noteId],
          );
        }
        await transaction.insert('sync_conflicts', {
          'owner_id': ownerId,
          'note_id': noteId,
          'remote_payload_json': null,
          'remote_revision': result['revision'],
          'remote_deleted': status == 'deleted' ? 1 : 0,
          'reason': status,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        return;
      }

      await transaction.delete(
        'sync_outbox',
        where: 'owner_id = ? AND operation_id = ?',
        whereArgs: [ownerId, operationId],
      );
      if (note == null) {
        if (isDelete) {
          await _deleteNoteFolderMembership(transaction, noteId);
        }
        return;
      }
      if (isDelete) {
        if (note['deleted_at'] == null) {
          await _markConflict(
            transaction,
            noteId,
            remotePayload: null,
            remoteRevision: null,
            remoteDeleted: true,
            reason: 'delete_raced_with_restore',
          );
          return;
        }
        await transaction.delete(
          'notes',
          where: 'owner_id = ? AND note_id = ?',
          whereArgs: [ownerId, noteId],
        );
        await transaction.delete(
          'sync_conflicts',
          where: 'owner_id = ? AND note_id = ?',
          whereArgs: [ownerId, noteId],
        );
        await _deleteNoteFolderMembership(transaction, noteId);
        return;
      }

      final revision = result['revision'];
      if (revision is! int) {
        throw StateError('Server did not return a note revision.');
      }
      final changedDuringRequest =
          note['updated_at'] != operation['client_updated_at'];
      final nextState = note['sync_state'] == 'pending_delete'
          ? 'pending_delete'
          : changedDuringRequest
          ? 'pending'
          : 'synced';
      await transaction.update(
        'notes',
        {'base_revision': revision, 'sync_state': nextState},
        where: 'owner_id = ? AND note_id = ?',
        whereArgs: [ownerId, noteId],
      );
      if (nextState != 'synced') {
        final updated = await _findNoteRow(noteId, executor: transaction);
        if (updated != null) {
          await _queueRow(transaction, updated);
        }
      }
    });
    if (metadataError != null) {
      throw StateError(metadataError!);
    }
  }

  Future<String?> _recordFolderSyncResult(
    DatabaseExecutor transaction,
    Map<String, Object?> operation,
    Map<String, Object?> result,
  ) async {
    final operationId = operation['operation_id']! as String;
    final type = operation['type']! as String;
    final entityId =
        (operation['folder_id'] ??
                operation['note_id'] ??
                operation['entity_id'])!
            as String;
    final status = result['status']! as String;
    final accepted =
        status == 'applied' ||
        status == 'deleted' ||
        status == 'already_deleted';

    if (accepted) {
      await transaction.delete(
        'folder_sync_outbox',
        where: 'owner_id = ? AND operation_id = ?',
        whereArgs: [ownerId, operationId],
      );
      if (type == 'folder.delete' ||
          (type == 'folder.upsert' && status != 'applied')) {
        await transaction.delete(
          'note_folder_memberships',
          where: 'owner_id = ? AND folder_id = ?',
          whereArgs: [ownerId, entityId],
        );
        await transaction.delete(
          'note_folders',
          where: 'owner_id = ? AND folder_id = ?',
          whereArgs: [ownerId, entityId],
        );
      } else if (type == 'folder.upsert' && result['name'] is String) {
        final laterOperations = await transaction.query(
          'folder_sync_outbox',
          columns: ['operation_id'],
          where:
              'owner_id = ? AND entity_type = ? AND entity_id = ? '
              'AND operation_id != ? AND blocked = 0',
          whereArgs: [ownerId, 'folder', entityId, operationId],
          limit: 1,
        );
        final current = await transaction.query(
          'note_folders',
          columns: ['name', 'parent_folder_id'],
          where: 'owner_id = ? AND folder_id = ?',
          whereArgs: [ownerId, entityId],
          limit: 1,
        );
        if (laterOperations.isEmpty &&
            current.isNotEmpty &&
            current.single['name'] == operation['name'] &&
            current.single['parent_folder_id'] ==
                operation['parent_folder_id']) {
          await transaction.update(
            'note_folders',
            {
              'name': result['name'],
              if (result['updated_at'] is String)
                'updated_at': result['updated_at'],
            },
            where: 'owner_id = ? AND folder_id = ?',
            whereArgs: [ownerId, entityId],
          );
        }
      }
      return null;
    }

    if (status == 'not_empty') {
      await transaction.delete(
        'folder_sync_outbox',
        where: 'owner_id = ? AND operation_id = ?',
        whereArgs: [ownerId, operationId],
      );
      final remoteFolder = result['folder'];
      if (remoteFolder is Map) {
        await _applyRemoteFolder(
          transaction,
          Map<String, Object?>.from(remoteFolder),
        );
      }
      return '文件夹在其他设备上已有子目录或笔记归属，已恢复；请先清空后再删除。';
    }

    if (status == 'invalid_parent') {
      await transaction.update(
        'folder_sync_outbox',
        {'blocked': 1},
        where: 'owner_id = ? AND operation_id = ?',
        whereArgs: [ownerId, operationId],
      );
      final remoteFolder = result['folder'];
      if (remoteFolder is Map) {
        await _applyRemoteFolder(
          transaction,
          Map<String, Object?>.from(remoteFolder),
        );
      }
      return '文件夹的上级目录已不存在或会形成循环，本次目录变更已暂停。';
    }

    if (status == 'folder_deleted' ||
        status == 'note_deleted' ||
        status == 'note_missing') {
      await transaction.delete(
        'folder_sync_outbox',
        where: 'owner_id = ? AND operation_id = ?',
        whereArgs: [ownerId, operationId],
      );
      if (type == 'membership.set') {
        await _deleteNoteFolderMembership(transaction, entityId);
      }
      return status == 'note_missing'
          ? '笔记尚未同步到服务器，文件夹归属操作已暂停。'
          : '目标笔记或文件夹已在服务器删除，归属操作未应用。';
    }

    throw StateError('Unexpected directory sync result: $status');
  }

  Future<void> _applyRemoteFolder(
    DatabaseExecutor transaction,
    Map<String, Object?> remote,
  ) async {
    final folderId = remote['folder_id'];
    final name = remote['name'];
    final parentFolderId = remote['parent_folder_id'];
    if (folderId is! String ||
        name is! String ||
        (parentFolderId != null && parentFolderId is! String)) {
      throw const FormatException('Invalid remote folder payload.');
    }
    final parentId = parentFolderId as String?;
    if (parentId != null) {
      final parent = await transaction.query(
        'note_folders',
        columns: ['folder_id', 'parent_folder_id'],
        where: 'owner_id = ? AND folder_id = ?',
        whereArgs: [ownerId, parentId],
        limit: 1,
      );
      if (parent.isEmpty) {
        throw StateError('Remote folder parent has not been applied.');
      }
      String? ancestorId = parentId;
      final visited = <String>{};
      while (ancestorId != null) {
        if (ancestorId == folderId || !visited.add(ancestorId)) {
          throw StateError('Remote folder hierarchy contains a cycle.');
        }
        final ancestors = await transaction.query(
          'note_folders',
          columns: ['parent_folder_id'],
          where: 'owner_id = ? AND folder_id = ?',
          whereArgs: [ownerId, ancestorId],
          limit: 1,
        );
        ancestorId = ancestors.isEmpty
            ? null
            : ancestors.single['parent_folder_id'] as String?;
      }
    }
    final existing = await transaction.query(
      'note_folders',
      where: 'owner_id = ? AND folder_id = ?',
      whereArgs: [ownerId, folderId],
      limit: 1,
    );
    final updatedAt = remote['updated_at'] is String
        ? remote['updated_at']! as String
        : DateTime.now().toUtc().toIso8601String();
    await transaction.insert('note_folders', {
      'owner_id': ownerId,
      'folder_id': folderId,
      'parent_folder_id': parentFolderId,
      'name': name,
      'created_at': existing.isEmpty
          ? updatedAt
          : existing.single['created_at'],
      'updated_at': updatedAt,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<int> readSyncCursor() async {
    final rows = await _database.query(
      'sync_cursors',
      columns: ['cursor'],
      where: 'owner_id = ?',
      whereArgs: [ownerId],
      limit: 1,
    );
    return rows.isEmpty ? 0 : rows.single['cursor']! as int;
  }

  Future<void> applySyncPage(Map<String, Object?> payload) async {
    final cursor = payload['next_cursor'];
    final changes = payload['changes'];
    if (cursor is! int || changes is! List) {
      throw const FormatException('Invalid sync pull response.');
    }

    await _database.transaction((transaction) async {
      for (final rawChange in changes) {
        if (rawChange is! Map) {
          throw const FormatException('Invalid sync change.');
        }
        final change = Map<String, Object?>.from(rawChange);
        if (change['entity_type'] == 'folder') {
          await _applyFolderChange(transaction, change);
          continue;
        }
        if (change['entity_type'] == 'membership') {
          await _applyMembershipChange(transaction, change);
          continue;
        }
        if (change['entity_type'] != 'note') {
          continue;
        }
        final noteId = change['entity_id']! as String;
        final existing = await _findNoteRow(noteId, executor: transaction);
        if (change['action'] == 'delete') {
          if (existing != null &&
              (existing['sync_state'] != 'synced' ||
                  await _hasOutbox(transaction, noteId))) {
            await _markConflict(
              transaction,
              noteId,
              remotePayload: null,
              remoteRevision: null,
              remoteDeleted: true,
              reason: 'remote_delete',
            );
          } else if (existing != null) {
            final data = change['data'];
            final deletedAt = data is Map && data['deleted_at'] is String
                ? data['deleted_at'] as String
                : DateTime.now().toUtc().toIso8601String();
            await transaction.update(
              'notes',
              {
                'deleted_at': deletedAt,
                'updated_at': deletedAt,
                'sync_state': 'synced',
              },
              where: 'owner_id = ? AND note_id = ?',
              whereArgs: [ownerId, noteId],
            );
            await _deleteNoteFolderMembership(transaction, noteId);
          } else {
            await _deleteNoteFolderMembership(transaction, noteId);
          }
          continue;
        }
        if (change['action'] != 'upsert' || change['data'] is! Map) {
          continue;
        }

        final remote = Map<String, Object?>.from(change['data'] as Map);
        if (existing != null &&
            (existing['sync_state'] != 'synced' ||
                await _hasOutbox(transaction, noteId))) {
          await _markConflict(
            transaction,
            noteId,
            remotePayload: remote,
            remoteRevision: remote['revision'] as int?,
            remoteDeleted: false,
            reason: 'remote_update',
          );
          continue;
        }
        final updatedAt =
            remote['updated_at'] as String? ??
            remote['client_updated_at'] as String? ??
            DateTime.now().toUtc().toIso8601String();
        await transaction.insert('notes', {
          'owner_id': ownerId,
          'note_id': noteId,
          'title': remote['title'] as String? ?? '',
          'content_markdown': remote['content_markdown'] as String? ?? '',
          'created_at':
              existing?['created_at'] ??
              remote['client_updated_at'] as String? ??
              updatedAt,
          'updated_at': updatedAt,
          'base_revision': remote['revision'] as int? ?? 0,
          'document_id': remote['document_id'],
          'version_id': remote['version_id'],
          'anchor_json': remote['anchor'] == null
              ? null
              : jsonEncode(remote['anchor']),
          'deleted_at': null,
          'sync_state': 'synced',
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        await transaction.delete(
          'sync_conflicts',
          where: 'owner_id = ? AND note_id = ?',
          whereArgs: [ownerId, noteId],
        );
      }
      await transaction.insert('sync_cursors', {
        'owner_id': ownerId,
        'cursor': cursor,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<Map<String, Object?>?> conflictFor(String noteId) async {
    final rows = await _database.query(
      'sync_conflicts',
      where: 'owner_id = ? AND note_id = ?',
      whereArgs: [ownerId, noteId],
      limit: 1,
    );
    if (rows.isEmpty) {
      return null;
    }
    final conflict = Map<String, Object?>.from(rows.single);
    final json = conflict['remote_payload_json'];
    conflict['remote_payload'] = json == null
        ? null
        : jsonDecode(json as String);
    return conflict;
  }

  Future<MarkdownNote?> resolveConflictKeepLocal(String noteId) async {
    return _database.transaction((transaction) async {
      final note = await _findNoteRow(noteId, executor: transaction);
      final conflictRows = await transaction.query(
        'sync_conflicts',
        where: 'owner_id = ? AND note_id = ?',
        whereArgs: [ownerId, noteId],
        limit: 1,
      );
      if (note == null || conflictRows.isEmpty) {
        return null;
      }
      final conflict = conflictRows.single;
      await transaction.delete(
        'sync_outbox',
        where: 'owner_id = ? AND note_id = ?',
        whereArgs: [ownerId, noteId],
      );
      await transaction.delete(
        'sync_conflicts',
        where: 'owner_id = ? AND note_id = ?',
        whereArgs: [ownerId, noteId],
      );

      if (conflict['remote_deleted'] == 1) {
        final now = DateTime.now().toUtc().toIso8601String();
        final replacement = <String, Object?>{
          ...note,
          'note_id': _newUuid(),
          'created_at': now,
          'updated_at': now,
          'base_revision': 0,
          'deleted_at': null,
          'sync_state': 'pending',
        };
        await transaction.delete(
          'notes',
          where: 'owner_id = ? AND note_id = ?',
          whereArgs: [ownerId, noteId],
        );
        await transaction.insert('notes', replacement);
        await _transferNoteFolderMembership(
          transaction,
          noteId,
          replacement['note_id']! as String,
        );
        await _queueRow(transaction, replacement);
        return MarkdownNote.fromMap(replacement);
      }

      final remotePayloadJson = conflict['remote_payload_json'];
      final remotePayload = remotePayloadJson == null
          ? null
          : jsonDecode(remotePayloadJson as String);
      final remoteRevision =
          conflict['remote_revision'] ??
          (remotePayload is Map ? remotePayload['revision'] : null);
      if (remoteRevision is! int) {
        throw StateError('远端修订号尚未拉取，暂时无法解决冲突。');
      }
      final nextState = note['deleted_at'] == null
          ? 'pending'
          : 'pending_delete';
      await transaction.update(
        'notes',
        {'base_revision': remoteRevision, 'sync_state': nextState},
        where: 'owner_id = ? AND note_id = ?',
        whereArgs: [ownerId, noteId],
      );
      final updated = await _findNoteRow(noteId, executor: transaction);
      await _queueRow(transaction, updated!);
      return MarkdownNote.fromMap(updated);
    });
  }

  Future<void> resolveConflictUseRemote(String noteId) async {
    await _database.transaction((transaction) async {
      final rows = await transaction.query(
        'sync_conflicts',
        where: 'owner_id = ? AND note_id = ?',
        whereArgs: [ownerId, noteId],
        limit: 1,
      );
      if (rows.isEmpty) {
        return;
      }
      final conflict = rows.single;
      await transaction.delete(
        'sync_outbox',
        where: 'owner_id = ? AND note_id = ?',
        whereArgs: [ownerId, noteId],
      );
      final remoteJson = conflict['remote_payload_json'];
      if (conflict['remote_deleted'] == 1 || remoteJson == null) {
        if (conflict['remote_deleted'] != 1) {
          throw StateError('远端版本尚未拉取，暂时无法采用云端版本。');
        }
        await transaction.delete(
          'notes',
          where: 'owner_id = ? AND note_id = ?',
          whereArgs: [ownerId, noteId],
        );
        await _deleteNoteFolderMembership(transaction, noteId);
      } else {
        final remote = Map<String, Object?>.from(
          jsonDecode(remoteJson as String) as Map,
        );
        final now = DateTime.now().toUtc().toIso8601String();
        await transaction.insert('notes', {
          'owner_id': ownerId,
          'note_id': noteId,
          'title': remote['title'] as String? ?? '',
          'content_markdown': remote['content_markdown'] as String? ?? '',
          'created_at': now,
          'updated_at':
              remote['updated_at'] as String? ??
              remote['client_updated_at'] as String? ??
              now,
          'base_revision': remote['revision'] as int? ?? 0,
          'document_id': remote['document_id'],
          'version_id': remote['version_id'],
          'anchor_json': remote['anchor'] == null
              ? null
              : jsonEncode(remote['anchor']),
          'deleted_at': null,
          'sync_state': 'synced',
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await transaction.delete(
        'sync_conflicts',
        where: 'owner_id = ? AND note_id = ?',
        whereArgs: [ownerId, noteId],
      );
    });
  }

  Future<bool> _hasOutbox(DatabaseExecutor executor, String noteId) async {
    final rows = await executor.query(
      'sync_outbox',
      columns: ['operation_id'],
      where: 'owner_id = ? AND note_id = ?',
      whereArgs: [ownerId, noteId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<bool> _hasFolderOutbox(
    DatabaseExecutor executor,
    String entityType,
    String entityId,
  ) async {
    final rows = await executor.query(
      'folder_sync_outbox',
      columns: ['operation_id'],
      where:
          'owner_id = ? AND entity_type = ? AND entity_id = ? AND blocked = 0',
      whereArgs: [ownerId, entityType, entityId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<void> _applyFolderChange(
    DatabaseExecutor transaction,
    Map<String, Object?> change,
  ) async {
    final folderId = change['entity_id'];
    if (folderId is! String) {
      throw const FormatException('Invalid folder change ID.');
    }
    if (await _hasFolderOutbox(transaction, 'folder', folderId)) {
      return;
    }
    if (change['action'] == 'delete') {
      await transaction.delete(
        'note_folder_memberships',
        where: 'owner_id = ? AND folder_id = ?',
        whereArgs: [ownerId, folderId],
      );
      await transaction.delete(
        'note_folders',
        where: 'owner_id = ? AND folder_id = ?',
        whereArgs: [ownerId, folderId],
      );
      return;
    }
    if (change['action'] == 'upsert' && change['data'] == null) {
      return;
    }
    if (change['action'] != 'upsert' || change['data'] is! Map) {
      throw const FormatException('Invalid folder change payload.');
    }
    final remote = Map<String, Object?>.from(change['data'] as Map);
    if (remote['folder_id'] != folderId) {
      throw const FormatException('Folder change ID does not match payload.');
    }
    await _applyRemoteFolder(transaction, remote);
  }

  Future<void> _applyMembershipChange(
    DatabaseExecutor transaction,
    Map<String, Object?> change,
  ) async {
    final noteId = change['entity_id'];
    if (noteId is! String) {
      throw const FormatException('Invalid membership change ID.');
    }
    if (await _hasFolderOutbox(transaction, 'membership', noteId)) {
      return;
    }
    if (change['action'] == 'delete') {
      final note = await _findNoteRow(noteId, executor: transaction);
      if (note != null &&
          (note['sync_state'] != 'synced' ||
              await _hasOutbox(transaction, noteId))) {
        return;
      }
      await _deleteNoteFolderMembership(transaction, noteId);
      return;
    }
    if (change['action'] == 'upsert' && change['data'] == null) {
      return;
    }
    if (change['action'] != 'upsert' || change['data'] is! Map) {
      throw const FormatException('Invalid membership change payload.');
    }
    final remote = Map<String, Object?>.from(change['data'] as Map);
    final remoteNoteId = remote['note_id'];
    final folderId = remote['folder_id'];
    if (remoteNoteId != noteId || (folderId != null && folderId is! String)) {
      throw const FormatException('Invalid remote membership payload.');
    }
    if (folderId == null) {
      await _deleteNoteFolderMembership(transaction, noteId);
      return;
    }
    final folderRows = await transaction.query(
      'note_folders',
      columns: ['folder_id'],
      where: 'owner_id = ? AND folder_id = ?',
      whereArgs: [ownerId, folderId],
      limit: 1,
    );
    if (folderRows.isEmpty) {
      throw StateError('Remote membership folder has not been applied.');
    }
    await transaction.insert('note_folder_memberships', {
      'owner_id': ownerId,
      'note_id': noteId,
      'folder_id': folderId,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _markConflict(
    DatabaseExecutor executor,
    String noteId, {
    required Object? remotePayload,
    required int? remoteRevision,
    required bool remoteDeleted,
    required String reason,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await executor.update(
      'notes',
      {'sync_state': 'conflict'},
      where: 'owner_id = ? AND note_id = ?',
      whereArgs: [ownerId, noteId],
    );
    await executor.update(
      'sync_outbox',
      {'blocked': 1},
      where: 'owner_id = ? AND note_id = ?',
      whereArgs: [ownerId, noteId],
    );
    await executor.insert('sync_conflicts', {
      'owner_id': ownerId,
      'note_id': noteId,
      'remote_payload_json': remotePayload == null
          ? null
          : jsonEncode(remotePayload),
      'remote_revision': remoteRevision,
      'remote_deleted': remoteDeleted ? 1 : 0,
      'reason': reason,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _queueRow(
    DatabaseExecutor executor,
    Map<String, Object?> row,
  ) async {
    if (row['sync_state'] == 'conflict' ||
        await _hasOutbox(executor, row['note_id']! as String)) {
      return;
    }
    final isDelete = row['sync_state'] == 'pending_delete';
    final operationId = _newUuid();
    final operation = isDelete
        ? <String, Object?>{
            'operation_id': operationId,
            'type': 'note.delete',
            'entity_id': row['note_id'],
          }
        : <String, Object?>{
            'operation_id': operationId,
            'type': 'note.upsert',
            'note_id': row['note_id'],
            'title': row['title'],
            'document_id': row['document_id'],
            'version_id': row['version_id'],
            'content_format': 'markdown',
            'content_markdown': row['content_markdown'],
            'base_revision': row['base_revision'],
            'client_updated_at': row['updated_at'],
            'anchor': null,
          };
    await executor.insert('sync_outbox', {
      'operation_id': operationId,
      'owner_id': ownerId,
      'note_id': row['note_id'],
      'payload_json': jsonEncode(operation),
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'blocked': 0,
    });
  }

  Future<void> _queueFolderOperation(
    DatabaseExecutor executor,
    String type,
    String entityId,
    Map<String, Object?> fields,
  ) async {
    await executor.delete(
      'folder_sync_outbox',
      where:
          'owner_id = ? AND entity_type = ? AND entity_id = ? AND blocked = 1',
      whereArgs: [
        ownerId,
        type.startsWith('folder.') ? 'folder' : 'membership',
        entityId,
      ],
    );
    final operationId = _newUuid();
    final operation = <String, Object?>{
      'operation_id': operationId,
      'type': type,
      ...fields,
    };
    await executor.insert('folder_sync_outbox', {
      'operation_id': operationId,
      'owner_id': ownerId,
      'entity_type': type.startsWith('folder.') ? 'folder' : 'membership',
      'entity_id': entityId,
      'payload_json': jsonEncode(operation),
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'blocked': 0,
    });
  }

  static Future<void> _createSyncTables(DatabaseExecutor db) async {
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
      CREATE INDEX sync_outbox_owner_order_idx
      ON sync_outbox (owner_id, blocked, created_at)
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
  }

  static Future<void> _createFolderTables(DatabaseExecutor db) async {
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
      CREATE INDEX note_folders_owner_parent_name_idx
      ON note_folders (owner_id, parent_folder_id, name)
    ''');
    await db.execute('''
      CREATE TABLE note_folder_memberships (
        owner_id TEXT NOT NULL,
        note_id TEXT NOT NULL,
        folder_id TEXT NOT NULL,
        PRIMARY KEY (owner_id, note_id)
      )
    ''');
    await db.execute('''
      CREATE INDEX note_folder_memberships_owner_folder_idx
      ON note_folder_memberships (owner_id, folder_id)
    ''');
  }

  static Future<void> _createFolderSyncTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE folder_sync_outbox (
        operation_id TEXT PRIMARY KEY,
        owner_id TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        created_at TEXT NOT NULL,
        blocked INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE INDEX folder_sync_outbox_owner_order_idx
      ON folder_sync_outbox (owner_id, blocked, created_at)
    ''');
  }

  static Future<void> _queueLegacyFolderData(DatabaseExecutor db) async {
    final folderRows = await db.query(
      'note_folders',
      orderBy: 'owner_id ASC, created_at ASC, folder_id ASC',
    );
    final foldersByOwner = <String, Map<String, Map<String, Object?>>>{};
    for (final row in folderRows) {
      final ownerId = row['owner_id']! as String;
      final folderId = row['folder_id']! as String;
      foldersByOwner.putIfAbsent(ownerId, () => {})[folderId] = row;
    }

    final membershipRows = await db.query(
      'note_folder_memberships',
      orderBy: 'owner_id ASC, note_id ASC',
    );
    final membershipsByOwner = <String, List<Map<String, Object?>>>{};
    for (final row in membershipRows) {
      final ownerId = row['owner_id']! as String;
      membershipsByOwner.putIfAbsent(ownerId, () => []).add(row);
    }

    final ownerIds = {
      ...foldersByOwner.keys,
      ...membershipsByOwner.keys,
    }.toList()..sort();
    final migrationTime = DateTime.now().toUtc().toIso8601String();
    for (final ownerId in ownerIds) {
      final pendingFolders = Map<String, Map<String, Object?>>.of(
        foldersByOwner[ownerId] ?? const {},
      );
      final emittedFolderIds = <String>{};
      while (pendingFolders.isNotEmpty) {
        final readyFolders =
            pendingFolders.values.where((folder) {
              final parentId = folder['parent_folder_id'] as String?;
              return parentId == null || emittedFolderIds.contains(parentId);
            }).toList()..sort((left, right) {
              final createdOrder = (left['created_at']! as String).compareTo(
                right['created_at']! as String,
              );
              return createdOrder != 0
                  ? createdOrder
                  : (left['folder_id']! as String).compareTo(
                      right['folder_id']! as String,
                    );
            });
        if (readyFolders.isEmpty) {
          throw StateError(
            'Cannot migrate a folder tree with missing parents.',
          );
        }
        for (final folder in readyFolders) {
          final folderId = folder['folder_id']! as String;
          await _insertFolderSyncOperation(
            db,
            ownerId: ownerId,
            entityType: 'folder',
            entityId: folderId,
            type: 'folder.upsert',
            createdAt: migrationTime,
            fields: {
              'folder_id': folderId,
              'name': folder['name'],
              'parent_folder_id': folder['parent_folder_id'],
            },
          );
          emittedFolderIds.add(folderId);
          pendingFolders.remove(folderId);
        }
      }

      for (final membership in membershipsByOwner[ownerId] ?? const []) {
        final noteId = membership['note_id']! as String;
        await _insertFolderSyncOperation(
          db,
          ownerId: ownerId,
          entityType: 'membership',
          entityId: noteId,
          type: 'membership.set',
          createdAt: migrationTime,
          fields: {'note_id': noteId, 'folder_id': membership['folder_id']},
        );
      }
    }
  }

  static Future<void> _insertFolderSyncOperation(
    DatabaseExecutor executor, {
    required String ownerId,
    required String entityType,
    required String entityId,
    required String type,
    required String createdAt,
    required Map<String, Object?> fields,
  }) async {
    final operationId = _newUuid();
    final operation = <String, Object?>{
      'operation_id': operationId,
      'type': type,
      ...fields,
    };
    await executor.insert('folder_sync_outbox', {
      'operation_id': operationId,
      'owner_id': ownerId,
      'entity_type': entityType,
      'entity_id': entityId,
      'payload_json': jsonEncode(operation),
      'created_at': createdAt,
      'blocked': 0,
    });
  }

  static Future<void> _queueLegacyRow(
    DatabaseExecutor executor,
    Map<String, Object?> row,
  ) async {
    final operationId = _newUuid();
    final isDelete = row['sync_state'] == 'pending_delete';
    final noteId = row['note_id']! as String;
    final operation = isDelete
        ? <String, Object?>{
            'operation_id': operationId,
            'type': 'note.delete',
            'entity_id': noteId,
          }
        : <String, Object?>{
            'operation_id': operationId,
            'type': 'note.upsert',
            'note_id': noteId,
            'title': row['title'],
            'document_id': row['document_id'],
            'version_id': row['version_id'],
            'content_format': 'markdown',
            'content_markdown': row['content_markdown'],
            'base_revision': row['base_revision'],
            'client_updated_at': row['updated_at'],
            'anchor': null,
          };
    await executor.insert('sync_outbox', {
      'operation_id': operationId,
      'owner_id': row['owner_id'],
      'note_id': noteId,
      'payload_json': jsonEncode(operation),
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'blocked': 0,
    });
  }

  @override
  Future<void> close() => _database.close();

  static String _newUuid() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0'));
    final value = hex.join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }
}
