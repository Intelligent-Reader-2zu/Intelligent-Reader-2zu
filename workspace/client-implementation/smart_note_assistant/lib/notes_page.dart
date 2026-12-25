import 'dart:async';

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'app_settings.dart';
import 'ai_note_assist_api.dart';
import 'auth_api.dart';
import 'markdown_note.dart';
import 'markdown_file_service.dart';
import 'markdown_math.dart';
import 'markdown_styles.dart';
import 'note_folder.dart';
import 'note_sync_engine.dart';
import 'notes_repository.dart';
import 'settings_page.dart';
import 'social_api.dart';

const _unfiledMenuValue = '__unfiled__';

enum _NoteSortOrder {
  updatedNewest,
  updatedOldest,
  titleAscending,
  titleDescending,
}

enum _NoteSyncStatus {
  local('仅本机', Icons.storage_outlined),
  synced('已同步', Icons.cloud_done_outlined),
  pending('待同步', Icons.cloud_upload_outlined),
  retry('同步失败，待重试', Icons.sync_problem_outlined, warning: true),
  conflict('冲突待处理', Icons.sync_problem_outlined, warning: true);

  const _NoteSyncStatus(this.label, this.icon, {this.warning = false});

  final String label;
  final IconData icon;
  final bool warning;
}

String _noteSummary(String markdown) {
  final plainText = markdown
      .replaceAllMapped(
        RegExp(r'!\[([^\]]*)\]\([^)]+\)'),
        (match) => match.group(1) ?? '',
      )
      .replaceAllMapped(
        RegExp(r'\[([^\]]+)\]\([^)]+\)'),
        (match) => match.group(1) ?? '',
      )
      .replaceAll(RegExp(r'^\s*```[^\n]*$', multiLine: true), ' ')
      .replaceAll(RegExp(r'^\s*#{1,6}\s+', multiLine: true), '')
      .replaceAll(RegExp(r'^\s*>\s?', multiLine: true), '')
      .replaceAll(RegExp(r'^\s*(?:[-*+]|\d+\.)\s+', multiLine: true), '')
      .replaceAll(RegExp(r'^\s*(?:---+|\*\*\*+|___+)\s*$', multiLine: true), '')
      .replaceAll(RegExp(r'[*_~`]+'), '')
      .replaceAll('|', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (plainText.runes.length <= 140) {
    return plainText;
  }
  return '${String.fromCharCodes(plainText.runes.take(140))}...';
}

String _formatUpdatedAt(DateTime value) {
  final local = value.toLocal();
  String twoDigits(int number) => number.toString().padLeft(2, '0');
  return '更新于 ${local.year}-${twoDigits(local.month)}-${twoDigits(local.day)} '
      '${twoDigits(local.hour)}:${twoDigits(local.minute)}';
}

class NotesPage extends StatefulWidget {
  const NotesPage({
    required this.ownerId,
    this.repository,
    this.authApi,
    this.aiAssistApi,
    this.settings,
    this.markdownFileService,
    super.key,
  });

  final String ownerId;
  final NotesStore? repository;
  final AuthApi? authApi;
  final AiNoteAssistApi? aiAssistApi;
  final AppSettings? settings;
  final MarkdownFileService? markdownFileService;

  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  NotesStore? _repository;
  List<MarkdownNote> _notes = const [];
  List<NoteFolder> _folders = const [];
  Map<String, String> _noteFolderIds = const {};
  Set<String> _pendingMembershipNoteIds = const {};
  Object? _error;
  bool _isLoading = true;
  bool _ownsRepository = false;
  bool _isSyncing = false;
  bool _syncAgainRequested = false;
  String? _syncError;
  String? _selectedFolderId;
  bool _showUnfiledOnly = false;
  final Set<String> _expandedFolderIds = {};
  String _searchQuery = '';
  _NoteSortOrder _sortOrder = _NoteSortOrder.updatedNewest;
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadNotes();
  }

  Future<void> _loadNotes() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final repository =
          _repository ??
          widget.repository ??
          await NotesRepository.openDefault(ownerId: widget.ownerId);
      _ownsRepository = widget.repository == null;
      final notes = await repository.listNotes();
      final folders = await repository.listFolders();
      final noteFolderIds = await repository.listNoteFolderIds();
      final pendingMembershipNoteIds = repository is FolderSyncStatusStore
          ? await (repository as FolderSyncStatusStore)
                .pendingMembershipNoteIds()
          : const <String>{};
      if (mounted) {
        setState(() {
          _repository = repository;
          _notes = notes;
          _folders = folders;
          _noteFolderIds = noteFolderIds;
          _pendingMembershipNoteIds = pendingMembershipNoteIds;
          _isLoading = false;
        });
        if (widget.authApi != null) {
          unawaited(_syncNow());
        }
      } else if (_ownsRepository) {
        unawaited(repository.close());
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error;
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _syncNow() async {
    final repository = _repository;
    final authApi = widget.authApi;
    if (_isSyncing) {
      _syncAgainRequested = true;
      return;
    }
    if (repository is! NotesRepository || authApi == null || !mounted) {
      return;
    }
    setState(() {
      _isSyncing = true;
      _syncError = null;
    });
    try {
      await NoteSyncEngine(repository: repository, authApi: authApi).sync();
      await _refreshSyncData(repository);
    } catch (error) {
      if (mounted) {
        setState(() => _syncError = error.toString());
      }
      await _refreshSyncData(repository);
    } finally {
      if (mounted) {
        setState(() => _isSyncing = false);
      }
      if (_syncAgainRequested && mounted) {
        _syncAgainRequested = false;
        unawaited(_syncNow());
      }
    }
  }

  Future<void> _refreshSyncData(NotesRepository repository) async {
    final notes = await repository.listNotes();
    final folders = await repository.listFolders();
    final noteFolderIds = await repository.listNoteFolderIds();
    final pendingMembershipNoteIds = await repository
        .pendingMembershipNoteIds();
    if (!mounted) {
      return;
    }
    setState(() {
      _notes = notes;
      _folders = folders;
      _noteFolderIds = noteFolderIds;
      _pendingMembershipNoteIds = pendingMembershipNoteIds;
    });
  }

  Future<void> _openEditor([MarkdownNote? note]) async {
    final repository = _repository;
    if (repository == null) {
      return;
    }
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => NoteEditorPage(
          repository: repository,
          note: note,
          aiAssistApi: widget.aiAssistApi,
          markdownFontFamily: widget.settings?.markdownFontFamily,
          codeFontFamily: widget.settings?.codeFontFamily ?? 'monospace',
          initialFolderId: note == null && !_showUnfiledOnly
              ? _selectedFolderId
              : null,
        ),
      ),
    );
    if (saved == true && mounted) {
      _showMessage('已保存到本机');
      await _loadNotes();
    }
  }

  List<MarkdownNote> get _visibleNotes {
    final query = _searchQuery.trim().toLowerCase();
    final selectedFolderId = _selectedFolderId;
    final folderScope = selectedFolderId == null
        ? null
        : _folderSubtreeIds(selectedFolderId);
    final visible = _notes.where((note) {
      if (_showUnfiledOnly) {
        if (_noteFolderIds.containsKey(note.id)) {
          return false;
        }
      } else if (folderScope != null) {
        final noteFolderId = _noteFolderIds[note.id];
        if (noteFolderId == null || !folderScope.contains(noteFolderId)) {
          return false;
        }
      }
      return query.isEmpty ||
          note.title.toLowerCase().contains(query) ||
          note.contentMarkdown.toLowerCase().contains(query);
    }).toList();

    int compareNotes(MarkdownNote first, MarkdownNote second) {
      final comparison = switch (_sortOrder) {
        _NoteSortOrder.updatedNewest => second.updatedAt.compareTo(
          first.updatedAt,
        ),
        _NoteSortOrder.updatedOldest => first.updatedAt.compareTo(
          second.updatedAt,
        ),
        _NoteSortOrder.titleAscending => first.title.toLowerCase().compareTo(
          second.title.toLowerCase(),
        ),
        _NoteSortOrder.titleDescending => second.title.toLowerCase().compareTo(
          first.title.toLowerCase(),
        ),
      };
      return comparison == 0 ? first.id.compareTo(second.id) : comparison;
    }

    visible.sort(compareNotes);
    return visible;
  }

  Set<String> _folderSubtreeIds(String rootFolderId) {
    final descendants = <String>{rootFolderId};
    final pending = <String>[rootFolderId];
    for (var index = 0; index < pending.length; index++) {
      final parentId = pending[index];
      for (final folder in _folders) {
        if (folder.parentFolderId == parentId && descendants.add(folder.id)) {
          pending.add(folder.id);
        }
      }
    }
    return descendants;
  }

  String _folderPath(NoteFolder folder) {
    final byId = {for (final item in _folders) item.id: item};
    final path = <String>[folder.name];
    final visited = <String>{folder.id};
    var parentId = folder.parentFolderId;
    while (parentId != null && visited.add(parentId)) {
      final parent = byId[parentId];
      if (parent == null) {
        break;
      }
      path.add(parent.name);
      parentId = parent.parentFolderId;
    }
    return path.reversed.join(' / ');
  }

  void _expandFolderAncestors(NoteFolder folder) {
    final byId = {for (final item in _folders) item.id: item};
    var parentId = folder.parentFolderId;
    while (parentId != null) {
      _expandedFolderIds.add(parentId);
      parentId = byId[parentId]?.parentFolderId;
    }
  }

  String get _selectedFolderName {
    if (_showUnfiledOnly) {
      return '未分类';
    }
    final selectedFolderId = _selectedFolderId;
    if (selectedFolderId == null) {
      return '全部笔记';
    }
    for (final folder in _folders) {
      if (folder.id == selectedFolderId) {
        return _folderPath(folder);
      }
    }
    return '全部笔记';
  }

  void _selectAllNotes({required bool inDrawer}) {
    setState(() {
      _selectedFolderId = null;
      _showUnfiledOnly = false;
    });
    if (inDrawer) {
      Navigator.of(context).pop();
    }
  }

  void _selectUnfiledNotes({required bool inDrawer}) {
    setState(() {
      _selectedFolderId = null;
      _showUnfiledOnly = true;
    });
    if (inDrawer) {
      Navigator.of(context).pop();
    }
  }

  void _selectFolder(NoteFolder folder, {required bool inDrawer}) {
    setState(() {
      _selectedFolderId = folder.id;
      _showUnfiledOnly = false;
    });
    if (inDrawer) {
      Navigator.of(context).pop();
    }
  }

  Future<String?> _askFolderName({
    String? initialName,
    NoteFolder? parentFolder,
  }) async {
    var name = initialName ?? '';
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          initialName != null
              ? '重命名文件夹'
              : parentFolder == null
              ? '新建文件夹'
              : '在“${_folderPath(parentFolder)}”下新建子文件夹',
        ),
        content: TextFormField(
          key: const ValueKey('folder-name-input'),
          initialValue: initialName ?? '',
          autofocus: true,
          maxLength: 80,
          textInputAction: TextInputAction.done,
          onChanged: (value) => name = value,
          decoration: const InputDecoration(
            labelText: '文件夹名称',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, name),
            child: Text(initialName == null ? '创建' : '保存'),
          ),
        ],
      ),
    );
  }

  Future<void> _createFolder({NoteFolder? parentFolder}) async {
    final name = await _askFolderName(parentFolder: parentFolder);
    if (name == null) {
      return;
    }
    try {
      final folder = await _repository!.createFolder(
        name,
        parentFolderId: parentFolder?.id,
      );
      await _loadNotes();
      if (mounted) {
        setState(() {
          if (parentFolder != null) {
            _expandedFolderIds.add(parentFolder.id);
            _expandFolderAncestors(parentFolder);
          }
          _selectedFolderId = folder.id;
          _showUnfiledOnly = false;
        });
      }
    } catch (error) {
      _showFolderError(error);
    }
  }

  Future<void> _renameFolder(NoteFolder folder) async {
    final name = await _askFolderName(initialName: folder.name);
    if (name == null) {
      return;
    }
    try {
      await _repository!.renameFolder(folder.id, name);
      await _loadNotes();
    } catch (error) {
      _showFolderError(error);
    }
  }

  Future<void> _deleteFolder(NoteFolder folder) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除文件夹？'),
        content: Text('“${_folderPath(folder)}”只有在没有子文件夹和笔记时才能删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    try {
      await _repository!.deleteFolder(folder.id);
      await _loadNotes();
      if (mounted) {
        setState(() {
          _expandedFolderIds.remove(folder.id);
          if (_selectedFolderId == folder.id) {
            _selectedFolderId = null;
            _showUnfiledOnly = false;
          }
        });
      }
    } catch (error) {
      _showFolderError(error);
    }
  }

  Future<void> _moveNote(MarkdownNote note, String? folderId) async {
    try {
      await _repository!.moveNoteToFolder(note.id, folderId: folderId);
      if (mounted) {
        setState(() {
          if (folderId == null) {
            _noteFolderIds.remove(note.id);
          } else {
            _noteFolderIds[note.id] = folderId;
          }
        });
        if (_repository is FolderSyncStatusStore) {
          final pendingMembershipNoteIds =
              await (_repository as FolderSyncStatusStore)
                  .pendingMembershipNoteIds();
          if (mounted) {
            setState(
              () => _pendingMembershipNoteIds = pendingMembershipNoteIds,
            );
          }
        }
        unawaited(_syncNow());
      }
    } catch (error) {
      _showFolderError(error);
    }
  }

  Future<void> _importMarkdown() async {
    final repository = _repository;
    if (repository == null) {
      return;
    }
    try {
      final file =
          await (widget.markdownFileService ??
                  const PlatformMarkdownFileService())
              .pickMarkdownFile();
      if (file == null || !mounted) {
        return;
      }
      final baseName = p.basenameWithoutExtension(file.fileName).trim();
      final title = baseName.isEmpty
          ? '未命名笔记'
          : String.fromCharCodes(baseName.runes.take(120));
      final imported = await repository.saveNote(
        title: title,
        contentMarkdown: file.contents,
      );
      final targetFolderId = _showUnfiledOnly ? null : _selectedFolderId;
      if (targetFolderId != null) {
        await repository.moveNoteToFolder(
          imported.id,
          folderId: targetFolderId,
        );
      }
      if (!mounted) {
        return;
      }
      _searchController.clear();
      setState(() => _searchQuery = '');
      await _loadNotes();
      if (mounted) {
        _showMessage('已导入“${imported.title}”');
      }
    } catch (error) {
      if (mounted) {
        _showMessage('导入失败：$error', isError: true);
      }
    }
  }

  Future<void> _exportMarkdown(MarkdownNote note) async {
    try {
      final renderObject = context.findRenderObject();
      final sharePositionOrigin =
          renderObject is RenderBox && renderObject.hasSize
          ? renderObject.localToGlobal(Offset.zero) & renderObject.size
          : null;
      final saved =
          await (widget.markdownFileService ??
                  const PlatformMarkdownFileService())
              .saveMarkdownFile(
                suggestedName: _markdownExportName(note.title),
                contents: note.contentMarkdown,
                sharePositionOrigin: sharePositionOrigin,
              );
      if (saved && mounted) {
        _showMessage('已导出“${note.title}”');
      }
    } catch (error) {
      if (mounted) {
        _showMessage('导出失败：$error', isError: true);
      }
    }
  }

  Future<void> _shareNote(MarkdownNote note) async {
    final authApi = widget.authApi;
    if (authApi == null) {
      _showMessage('登录后才能分享笔记。', isError: true);
      return;
    }

    if (note.syncState != 'synced' ||
        _pendingMembershipNoteIds.contains(note.id)) {
      await _syncNow();
      final repository = _repository;
      MarkdownNote? refreshed;
      if (repository != null) {
        for (final item in await repository.listNotes()) {
          if (item.id == note.id) {
            refreshed = item;
            break;
          }
        }
      }
      if (refreshed == null ||
          refreshed.syncState != 'synced' ||
          _pendingMembershipNoteIds.contains(note.id)) {
        _showMessage('笔记尚未同步完成，请联网同步后再分享。', isError: true);
        return;
      }
      note = refreshed;
    }

    try {
      final socialApi = SocialApi(authApi: authApi);
      final friends = await socialApi.friends();
      if (!mounted) {
        return;
      }
      if (friends.isEmpty) {
        _showMessage('请先添加好友，再分享笔记。', isError: true);
        return;
      }
      final friend = await showDialog<SocialFriend>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('分享笔记'),
          content: SizedBox(
            width: 360,
            height: 320,
            child: ListView(
              children: [
                for (final item in friends)
                  ListTile(
                    leading: const CircleAvatar(
                      child: Icon(Icons.person_outline),
                    ),
                    title: Text(item.username),
                    subtitle: const Text('只读访问，有效期 30 天'),
                    onTap: () => Navigator.pop(context, item),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
          ],
        ),
      );
      if (friend == null) {
        return;
      }
      await socialApi.shareNote(noteId: note.id, recipientUserId: friend.id);
      if (mounted) {
        _showMessage('已向 ${friend.username} 分享“${note.title}”，授权有效 30 天。');
      }
    } catch (error) {
      if (mounted) {
        _showMessage('分享失败：$error', isError: true);
      }
    }
  }

  String _markdownExportName(String title) {
    var safeTitle = title
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .trim()
        .replaceAll(RegExp(r'[. ]+$'), '');
    if (safeTitle.isEmpty) {
      safeTitle = 'note';
    }
    if (RegExp(
      r'^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)',
      caseSensitive: false,
    ).hasMatch(safeTitle)) {
      safeTitle = '_$safeTitle';
    }
    return '$safeTitle.md';
  }

  void _showMessage(String message, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  void _showFolderError(Object error) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(error.toString())));
  }

  List<Widget> _buildFolderRows({
    required String? parentFolderId,
    required int depth,
    required bool inDrawer,
  }) {
    final children =
        _folders
            .where((folder) => folder.parentFolderId == parentFolderId)
            .toList()
          ..sort(
            (first, second) =>
                first.name.toLowerCase().compareTo(second.name.toLowerCase()),
          );
    final rows = <Widget>[];
    for (final folder in children) {
      final hasChildren = _folders.any(
        (candidate) => candidate.parentFolderId == folder.id,
      );
      final isExpanded = _expandedFolderIds.contains(folder.id);
      rows.add(
        Padding(
          padding: EdgeInsets.only(left: depth * 14),
          child: ListTile(
            key: ValueKey('folder-${folder.id}'),
            selected: _selectedFolderId == folder.id,
            leading: SizedBox(
              width: 48,
              child: Row(
                children: [
                  if (hasChildren)
                    SizedBox(
                      width: 24,
                      height: 32,
                      child: IconButton(
                        key: ValueKey('folder-expand-${folder.id}'),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        tooltip: isExpanded ? '折叠文件夹' : '展开文件夹',
                        onPressed: () {
                          setState(() {
                            if (isExpanded) {
                              _expandedFolderIds.remove(folder.id);
                            } else {
                              _expandedFolderIds.add(folder.id);
                            }
                          });
                        },
                        icon: Icon(
                          isExpanded ? Icons.expand_more : Icons.chevron_right,
                          size: 20,
                        ),
                      ),
                    )
                  else
                    const SizedBox(width: 24),
                  const Icon(Icons.folder_outlined, size: 20),
                ],
              ),
            ),
            title: Text(
              folder.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            dense: true,
            onTap: () => _selectFolder(folder, inDrawer: inDrawer),
            trailing: PopupMenuButton<String>(
              tooltip: '文件夹操作',
              onSelected: (action) {
                if (action == 'child') {
                  _createFolder(parentFolder: folder);
                } else if (action == 'rename') {
                  _renameFolder(folder);
                } else {
                  _deleteFolder(folder);
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'child', child: Text('在此新建子文件夹')),
                PopupMenuItem(value: 'rename', child: Text('重命名')),
                PopupMenuItem(value: 'delete', child: Text('删除')),
              ],
            ),
          ),
        ),
      );
      if (isExpanded) {
        rows.addAll(
          _buildFolderRows(
            parentFolderId: folder.id,
            depth: depth + 1,
            inDrawer: inDrawer,
          ),
        );
      }
    }
    return rows;
  }

  Widget _buildSidebar({required bool inDrawer}) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.surfaceContainerLow,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '工作区',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: '新建文件夹',
                    onPressed: _isLoading || _repository == null
                        ? null
                        : _createFolder,
                    icon: const Icon(Icons.create_new_folder_outlined),
                  ),
                ],
              ),
            ),
            ListTile(
              key: const ValueKey('folder-filter-all'),
              selected: _selectedFolderId == null && !_showUnfiledOnly,
              leading: const Icon(Icons.notes_outlined),
              title: const Text('全部笔记'),
              dense: true,
              onTap: () => _selectAllNotes(inDrawer: inDrawer),
            ),
            ListTile(
              key: const ValueKey('folder-filter-unfiled'),
              selected: _showUnfiledOnly,
              leading: const Icon(Icons.folder_open_outlined),
              title: const Text('未分类'),
              dense: true,
              onTap: () => _selectUnfiledNotes(inDrawer: inDrawer),
            ),
            const Divider(height: 20),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '文件夹',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: '新建文件夹',
                    onPressed: _isLoading || _repository == null
                        ? null
                        : _createFolder,
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
            ),
            if (_folders.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Text('还没有文件夹'),
              )
            else
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 12),
                  children: [
                    ..._buildFolderRows(
                      parentFolderId: null,
                      depth: 0,
                      inDrawer: inDrawer,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteNote(MarkdownNote note) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除笔记？'),
        content: Text('“${note.title}”将从笔记列表中移除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _repository?.deleteNote(note.id);
      await _loadNotes();
    }
  }

  Future<void> _resolveConflict(
    MarkdownNote note, {
    required bool keepLocal,
  }) async {
    final repository = _repository;
    if (repository is! NotesRepository) {
      return;
    }
    final conflict = await repository.conflictFor(note.id);
    if (conflict == null || !mounted) {
      return;
    }
    final remoteDeleted = conflict['remote_deleted'] == 1;
    final action = keepLocal
        ? remoteDeleted
              ? '将本地内容保存为一条新笔记'
              : '保留本地版本并覆盖云端版本'
        : remoteDeleted
        ? '接受云端删除并删除本地副本'
        : '采用云端版本替换本地内容';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('解决同步冲突？'),
        content: Text('$action。此操作会修改当前设备保存的笔记。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    try {
      if (keepLocal) {
        await repository.resolveConflictKeepLocal(note.id);
      } else {
        await repository.resolveConflictUseRemote(note.id);
      }
      await _loadNotes();
    } catch (error) {
      if (mounted) {
        setState(() => _syncError = error.toString());
      }
    }
  }

  @override
  void dispose() {
    if (_ownsRepository && _repository != null) {
      unawaited(_repository!.close());
    }
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final useDrawer = MediaQuery.of(context).size.width < 760;
    return Scaffold(
      drawer: useDrawer ? Drawer(child: _buildSidebar(inDrawer: true)) : null,
      appBar: AppBar(
        title: useDrawer
            ? Builder(
                builder: (context) => TextButton(
                  key: const ValueKey('folder-filter-open'),
                  onPressed: () => Scaffold.of(context).openDrawer(),
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.onSurface,
                    padding: EdgeInsets.zero,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.folder_open_outlined),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          _selectedFolderName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const Icon(Icons.arrow_drop_down),
                    ],
                  ),
                ),
              )
            : const Text('笔记'),
        actions: [
          IconButton(
            key: const ValueKey('import-markdown'),
            tooltip: '导入 Markdown',
            onPressed: _isLoading || _repository == null
                ? null
                : _importMarkdown,
            icon: const Icon(Icons.file_open_outlined),
          ),
          if (widget.settings != null)
            IconButton(
              key: const ValueKey('open-settings'),
              tooltip: '设置',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => AppSettingsPage(settings: widget.settings!),
                ),
              ),
              icon: const Icon(Icons.settings_outlined),
            ),
          if (widget.authApi != null)
            IconButton(
              tooltip: _syncError ?? (_isSyncing ? '正在同步' : '立即同步'),
              onPressed: _isSyncing ? null : _syncNow,
              icon: _isSyncing
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      _syncError == null
                          ? Icons.sync
                          : Icons.sync_problem_outlined,
                    ),
            ),
        ],
      ),
      floatingActionButton: useDrawer
          ? FloatingActionButton.extended(
              key: const ValueKey('create-note'),
              onPressed: _isLoading || _repository == null
                  ? null
                  : () => _openEditor(),
              icon: const Icon(Icons.add),
              label: const Text('新建笔记'),
            )
          : null,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: useDrawer
              ? _buildBody(context, wide: false)
              : Row(
                  children: [
                    SizedBox(width: 248, child: _buildSidebar(inDrawer: false)),
                    const VerticalDivider(width: 1),
                    Expanded(child: _buildBody(context, wide: true)),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, {required bool wide}) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.storage_outlined, size: 44),
              const SizedBox(height: 12),
              const Text('本地笔记库暂时无法打开。'),
              const SizedBox(height: 8),
              Text(
                '$_error',
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _loadNotes,
                icon: const Icon(Icons.refresh),
                label: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    final visibleNotes = _visibleNotes;
    return Column(
      children: [
        if (wide)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _selectedFolderName,
                        key: const ValueKey('current-note-folder'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      Text(
                        '${visibleNotes.length} 条笔记',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                FilledButton.icon(
                  key: const ValueKey('create-note'),
                  onPressed: _repository == null ? null : () => _openEditor(),
                  icon: const Icon(Icons.add),
                  label: const Text('新建笔记'),
                ),
              ],
            ),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(wide ? 24 : 16, 16, wide ? 24 : 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('note-search'),
                controller: _searchController,
                onChanged: (value) => setState(() => _searchQuery = value),
                decoration: InputDecoration(
                  hintText: '搜索标题和正文',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _searchQuery.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空搜索',
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                          },
                          icon: const Icon(Icons.clear),
                        ),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: DropdownButton<_NoteSortOrder>(
                  key: const ValueKey('note-sort-order'),
                  value: _sortOrder,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => _sortOrder = value);
                    }
                  },
                  items: const [
                    DropdownMenuItem(
                      value: _NoteSortOrder.updatedNewest,
                      child: Text('最近更新'),
                    ),
                    DropdownMenuItem(
                      value: _NoteSortOrder.updatedOldest,
                      child: Text('最早更新'),
                    ),
                    DropdownMenuItem(
                      value: _NoteSortOrder.titleAscending,
                      child: Text('标题 A-Z'),
                    ),
                    DropdownMenuItem(
                      value: _NoteSortOrder.titleDescending,
                      child: Text('标题 Z-A'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_syncError != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '同步暂不可用：$_syncError',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ),
        Expanded(
          child: visibleNotes.isEmpty
              ? _buildEmptyState()
              : ListView.separated(
                  padding: wide
                      ? const EdgeInsets.fromLTRB(24, 8, 24, 24)
                      : const EdgeInsets.fromLTRB(16, 8, 16, 96),
                  itemCount: visibleNotes.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final note = visibleNotes[index];
                    final summary = _noteSummary(note.contentMarkdown);
                    final syncStatus = _syncStatus(note);
                    return Card(
                      child: ListTile(
                        key: ValueKey('note-${note.id}'),
                        contentPadding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
                        title: Text(
                          note.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                summary.isEmpty ? '暂无内容' : summary,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 5),
                              Wrap(
                                spacing: 12,
                                runSpacing: 2,
                                children: [
                                  Text(
                                    _formatUpdatedAt(note.updatedAt),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                  _NoteStatus(
                                    label: syncStatus.label,
                                    icon: syncStatus.icon,
                                    warning: syncStatus.warning,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        onTap: () => _openEditor(note),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PopupMenuButton<String>(
                              tooltip: '移动到文件夹',
                              onSelected: (folderId) => _moveNote(
                                note,
                                folderId == _unfiledMenuValue ? null : folderId,
                              ),
                              itemBuilder: (context) => [
                                const PopupMenuItem(
                                  value: _unfiledMenuValue,
                                  child: Text('移至未分类'),
                                ),
                                const PopupMenuDivider(),
                                for (final folder in _folders)
                                  PopupMenuItem(
                                    value: folder.id,
                                    child: Text(_folderPath(folder)),
                                  ),
                              ],
                              icon: const Icon(Icons.drive_file_move_outlined),
                            ),
                            if (syncStatus == _NoteSyncStatus.conflict)
                              PopupMenuButton<String>(
                                tooltip: '解决同步冲突',
                                onSelected: (choice) => _resolveConflict(
                                  note,
                                  keepLocal: choice == 'local',
                                ),
                                itemBuilder: (context) => const [
                                  PopupMenuItem(
                                    value: 'local',
                                    child: Text('保留本地内容'),
                                  ),
                                  PopupMenuItem(
                                    value: 'remote',
                                    child: Text('采用云端版本'),
                                  ),
                                ],
                              ),
                            PopupMenuButton<String>(
                              tooltip: '更多操作',
                              onSelected: (action) {
                                if (action == 'export') {
                                  _exportMarkdown(note);
                                } else if (action == 'share') {
                                  _shareNote(note);
                                } else if (action == 'delete') {
                                  _deleteNote(note);
                                }
                              },
                              itemBuilder: (context) => [
                                const PopupMenuItem(
                                  value: 'export',
                                  child: Text('导出 Markdown'),
                                ),
                                if (widget.authApi != null)
                                  const PopupMenuItem(
                                    value: 'share',
                                    child: Text('分享给好友'),
                                  ),
                                if (wide) ...[
                                  const PopupMenuDivider(),
                                  const PopupMenuItem(
                                    value: 'delete',
                                    child: Text('删除笔记'),
                                  ),
                                ],
                              ],
                            ),
                            if (!wide)
                              IconButton(
                                tooltip: '删除笔记',
                                onPressed: () => _deleteNote(note),
                                icon: const Icon(Icons.delete_outline),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildEmptyState() {
    final hasNoNotes = _notes.isEmpty;
    final hasSearch = _searchQuery.trim().isNotEmpty;
    final heading = hasSearch
        ? '没有匹配的笔记'
        : hasNoNotes
        ? '还没有笔记'
        : _showUnfiledOnly
        ? '没有未分类笔记'
        : '这个文件夹还没有笔记';
    final description = hasSearch
        ? '试试其他标题或正文关键词。'
        : hasNoNotes
        ? '新建一条 Markdown 笔记，内容会保存在本机并在登录后同步。'
        : '可以在其他文件夹中移动笔记，或在此创建新笔记。';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasSearch ? Icons.search_off : Icons.note_alt_outlined,
              size: 56,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(heading, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(description, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }

  _NoteSyncStatus _syncStatus(MarkdownNote note) {
    if (note.syncState == 'conflict') {
      return _NoteSyncStatus.conflict;
    }
    if (note.syncState == 'pending' ||
        note.syncState == 'pending_delete' ||
        _pendingMembershipNoteIds.contains(note.id)) {
      return _syncError == null
          ? _NoteSyncStatus.pending
          : _NoteSyncStatus.retry;
    }
    return widget.authApi == null
        ? _NoteSyncStatus.local
        : _NoteSyncStatus.synced;
  }
}

class _NoteStatus extends StatelessWidget {
  const _NoteStatus({
    required this.label,
    required this.icon,
    this.warning = false,
  });

  final String label;
  final IconData icon;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = warning
        ? colors.onErrorContainer
        : colors.onSurfaceVariant;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: warning ? colors.errorContainer : colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: foreground),
            const SizedBox(width: 4),
            Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(color: foreground),
            ),
          ],
        ),
      ),
    );
  }
}

class NoteEditorPage extends StatefulWidget {
  const NoteEditorPage({
    required this.repository,
    this.note,
    this.aiAssistApi,
    this.markdownFontFamily,
    this.codeFontFamily = 'monospace',
    this.initialFolderId,
    super.key,
  });

  final NotesStore repository;
  final MarkdownNote? note;
  final AiNoteAssistApi? aiAssistApi;
  final String? markdownFontFamily;
  final String codeFontFamily;
  final String? initialFolderId;

  @override
  State<NoteEditorPage> createState() => _NoteEditorPageState();
}

class _NoteEditorPageState extends State<NoteEditorPage> {
  late final TextEditingController _titleController = TextEditingController(
    text: widget.note?.title ?? '',
  );
  late final TextEditingController _markdownController = TextEditingController(
    text: widget.note?.contentMarkdown ?? '',
  );
  bool _showPreview = false;
  bool _isSaving = false;
  bool _isGeneratingAi = false;
  ({String title, String markdown})? _lastAiEditSource;
  String? _error;

  bool get _hasDraft =>
      _titleController.text != (widget.note?.title ?? '') ||
      _markdownController.text != (widget.note?.contentMarkdown ?? '');

  @override
  void dispose() {
    _titleController.dispose();
    _markdownController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_isSaving) {
      return;
    }
    if (_titleController.text.trim().isEmpty) {
      setState(() => _error = '请填写笔记标题。');
      return;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      final savedNote = await widget.repository.saveNote(
        noteId: widget.note?.id,
        title: _titleController.text,
        contentMarkdown: _markdownController.text,
      );
      if (widget.note == null && widget.initialFolderId != null) {
        await widget.repository.moveNoteToFolder(
          savedNote.id,
          folderId: widget.initialFolderId,
        );
      }
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = '保存失败：$error');
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _generateAiSummary() async {
    final api = widget.aiAssistApi;
    if (api == null || _isGeneratingAi || _isSaving) {
      return;
    }
    if (_titleController.text.trim().isEmpty ||
        _markdownController.text.trim().isEmpty) {
      setState(() => _error = '请先填写标题和 Markdown 正文。');
      return;
    }

    setState(() {
      _isGeneratingAi = true;
      _error = null;
    });
    try {
      final result = await api.summarize(
        title: _titleController.text.trim(),
        contentMarkdown: _markdownController.text,
      );
      if (!mounted) {
        return;
      }
      setState(() => _isGeneratingAi = false);
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('AI 摘要建议'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(result.summary),
                  if (result.keywords.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const Text(
                      '关键词',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: result.keywords
                          .map((keyword) => Chip(label: Text(keyword)))
                          .toList(growable: false),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('关闭'),
            ),
            FilledButton.icon(
              onPressed: () {
                final keywordLine = result.keywords.isEmpty
                    ? ''
                    : '\n\n**关键词：** ${result.keywords.join('、')}';
                final suggestion = '## 摘要\n\n${result.summary}$keywordLine';
                final existing = _markdownController.text;
                setState(() {
                  _markdownController.text = existing.trim().isEmpty
                      ? suggestion
                      : '$suggestion\n\n$existing';
                  _showPreview = false;
                  _lastAiEditSource = null;
                });
                Navigator.of(dialogContext).pop();
              },
              icon: const Icon(Icons.playlist_add),
              label: const Text('插入笔记'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'AI 摘要暂不可用：$error');
      }
    } finally {
      if (mounted) {
        setState(() => _isGeneratingAi = false);
      }
    }
  }

  Future<void> _requestAiEdit() async {
    final api = widget.aiAssistApi;
    if (api == null || _isGeneratingAi || _isSaving) {
      return;
    }
    if (_titleController.text.trim().isEmpty ||
        _markdownController.text.trim().isEmpty) {
      setState(() => _error = '请先填写标题和 Markdown 正文。');
      return;
    }

    final instructionController = TextEditingController();
    setState(() => _error = null);
    try {
      final instruction = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('告诉 Agent 如何修改'),
          content: TextField(
            key: const ValueKey('ai-edit-instruction'),
            controller: instructionController,
            autofocus: true,
            minLines: 3,
            maxLines: 6,
            maxLength: 2000,
            decoration: const InputDecoration(
              hintText: '例如：统一标题层级，并修正列表格式',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final value = instructionController.text.trim();
                if (value.isNotEmpty) {
                  Navigator.of(dialogContext).pop(value);
                }
              },
              child: const Text('生成预览'),
            ),
          ],
        ),
      );
      if (!mounted || instruction == null) {
        return;
      }

      final sourceTitle = _titleController.text;
      final sourceMarkdown = _markdownController.text;
      setState(() => _isGeneratingAi = true);
      final edit = await api.editNote(
        title: sourceTitle.trim(),
        contentMarkdown: sourceMarkdown,
        instruction: instruction,
      );
      if (!mounted) {
        return;
      }
      setState(() => _isGeneratingAi = false);

      final shouldApply = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('AI 修改预览'),
          content: SizedBox(
            width: 620,
            height: 460,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('新标题：${edit.title}'),
                const SizedBox(height: 8),
                Expanded(
                  child: DefaultTabController(
                    length: 2,
                    child: Column(
                      children: [
                        const TabBar(
                          tabs: [
                            Tab(text: '修改后'),
                            Tab(text: '修改前'),
                          ],
                        ),
                        Expanded(
                          child: TabBarView(
                            children: [
                              SingleChildScrollView(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                child: MarkdownBody(
                                  data: edit.contentMarkdown,
                                  blockSyntaxes: markdownMathBlockSyntaxes,
                                  inlineSyntaxes: markdownMathInlineSyntaxes,
                                  builders: markdownMathBuilders,
                                  styleSheet: buildMarkdownStyleSheet(
                                    dialogContext,
                                    bodyFontFamily: widget.markdownFontFamily,
                                    codeFontFamily: widget.codeFontFamily,
                                  ),
                                ),
                              ),
                              SingleChildScrollView(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                child: SelectableText(sourceMarkdown),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('放弃'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('应用到编辑器'),
            ),
          ],
        ),
      );
      if (shouldApply == true && mounted) {
        setState(() {
          _lastAiEditSource = (
            title: _titleController.text,
            markdown: _markdownController.text,
          );
          _titleController.text = edit.title;
          _markdownController.text = edit.contentMarkdown;
          _showPreview = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'AI 修改暂不可用：$error');
      }
    } finally {
      instructionController.dispose();
      if (mounted) {
        setState(() => _isGeneratingAi = false);
      }
    }
  }

  void _undoAiEdit() {
    final source = _lastAiEditSource;
    if (source == null || _isSaving) {
      return;
    }
    setState(() {
      _titleController.text = source.title;
      _markdownController.text = source.markdown;
      _lastAiEditSource = null;
      _showPreview = false;
    });
  }

  void _onManualEdit(String _) {
    setState(() => _lastAiEditSource = null);
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final saveIcon = _isSaving
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.save_outlined);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.note == null ? '新建笔记' : '编辑笔记'),
        actions: [
          if (widget.aiAssistApi != null)
            IconButton(
              tooltip: '生成 AI 摘要',
              onPressed: _isGeneratingAi || _isSaving
                  ? null
                  : _generateAiSummary,
              icon: _isGeneratingAi
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.auto_awesome_outlined),
            ),
          if (widget.aiAssistApi != null)
            IconButton(
              tooltip: 'AI 修改笔记',
              onPressed: _isGeneratingAi || _isSaving ? null : _requestAiEdit,
              icon: _isGeneratingAi
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.edit_note_outlined),
            ),
          if (_lastAiEditSource != null)
            IconButton(
              tooltip: '撤销 AI 修改',
              onPressed: _isSaving ? null : _undoAiEdit,
              icon: const Icon(Icons.undo_outlined),
            ),
          if (wide)
            Tooltip(
              message: '保存',
              child: FilledButton.icon(
                onPressed: _isSaving ? null : _save,
                icon: saveIcon,
                label: const Text('保存笔记'),
              ),
            )
          else
            IconButton(
              tooltip: '保存',
              onPressed: _isSaving ? null : _save,
              icon: saveIcon,
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const ValueKey('note-title'),
                  controller: _titleController,
                  onChanged: _onManualEdit,
                  readOnly: _isSaving,
                  maxLength: 120,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: '标题',
                    hintText: '给这条笔记起个名字',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment<bool>(
                      value: false,
                      icon: Icon(Icons.edit_outlined),
                      label: Text('编辑'),
                    ),
                    ButtonSegment<bool>(
                      value: true,
                      icon: Icon(Icons.visibility_outlined),
                      label: Text('预览'),
                    ),
                  ],
                  selected: {_showPreview},
                  onSelectionChanged: (selection) {
                    setState(() => _showPreview = selection.first);
                  },
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: _NoteStatus(
                    label: _isSaving
                        ? '正在保存到本机'
                        : _hasDraft
                        ? '草稿未保存'
                        : widget.note == null
                        ? '新笔记尚未保存'
                        : '没有未保存的改动',
                    icon: _hasDraft ? Icons.edit_outlined : Icons.info_outline,
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Expanded(
                  child: Card(
                    clipBehavior: Clip.antiAlias,
                    child: _showPreview
                        ? Markdown(
                            data: _markdownController.text,
                            blockSyntaxes: markdownMathBlockSyntaxes,
                            inlineSyntaxes: markdownMathInlineSyntaxes,
                            builders: markdownMathBuilders,
                            styleSheet: buildMarkdownStyleSheet(
                              context,
                              bodyFontFamily: widget.markdownFontFamily,
                              codeFontFamily: widget.codeFontFamily,
                            ),
                          )
                        : TextField(
                            key: const ValueKey('note-markdown'),
                            controller: _markdownController,
                            onChanged: _onManualEdit,
                            readOnly: _isSaving,
                            style: TextStyle(
                              fontFamily: widget.markdownFontFamily,
                              fontSize: 16,
                              height: 1.65,
                            ),
                            expands: true,
                            minLines: null,
                            maxLines: null,
                            textAlignVertical: TextAlignVertical.top,
                            decoration: const InputDecoration(
                              hintText: '# 标题\n\n在这里编写 Markdown 笔记……\n\n支持 **加粗**、列表、引用和代码块。',
                              border: InputBorder.none,
                              contentPadding: EdgeInsets.all(16),
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
