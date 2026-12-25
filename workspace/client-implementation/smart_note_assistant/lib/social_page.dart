import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

import 'markdown_math.dart';
import 'social_api.dart';

class SocialHubPage extends StatefulWidget {
  const SocialHubPage({
    required this.api,
    required this.currentUserId,
    super.key,
  });

  final SocialApi api;
  final String currentUserId;

  @override
  State<SocialHubPage> createState() => _SocialHubPageState();
}

class _SocialHubPageState extends State<SocialHubPage> {
  final _searchController = TextEditingController();
  bool _loading = true;
  bool _searchable = true;
  bool _searching = false;
  String? _error;
  List<SocialUser> _results = const [];
  List<SocialFriend> _friends = const [];
  List<SocialFriendRequest> _requests = const [];
  List<SocialBlock> _blocks = const [];
  List<SocialConversation> _conversations = const [];
  List<SocialShare> _receivedShares = const [];
  List<SocialShare> _sentShares = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final values = await Future.wait<dynamic>([
        widget.api.isDiscoverable(),
        widget.api.friends(),
        widget.api.friendRequests(),
        widget.api.blocks(),
        widget.api.conversations(),
        widget.api.receivedShares(),
        widget.api.sentShares(),
      ]);
      if (!mounted) {
        return;
      }
      setState(() {
        _searchable = values[0] as bool;
        _friends = values[1] as List<SocialFriend>;
        _requests = values[2] as List<SocialFriendRequest>;
        _blocks = values[3] as List<SocialBlock>;
        _conversations = values[4] as List<SocialConversation>;
        _receivedShares = values[5] as List<SocialShare>;
        _sentShares = values[6] as List<SocialShare>;
        _loading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = error.toString();
        });
      }
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      await _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _search() async {
    final query = _searchController.text.trim();
    if (query.length < 3 || !_searchable) {
      setState(() => _results = const []);
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final results = await widget.api.searchUsers(query);
      if (mounted) {
        setState(() => _results = results);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _searching = false);
      }
    }
  }

  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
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
      ) ??
      false;

  Future<void> _openChat(SocialFriend friend) async {
    try {
      final conversation = await widget.api.createConversation(friend.id);
      if (!mounted) {
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SocialChatPage(
            api: widget.api,
            currentUserId: widget.currentUserId,
            conversation: conversation,
          ),
        ),
      );
      await _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _openSharedNote(SocialShare share) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SocialSharedNotePage(api: widget.api, share: share),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('好友与分享'),
          actions: [
            IconButton(
              tooltip: '刷新',
              onPressed: _loading ? null : _refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(icon: Icon(Icons.people_outline), text: '好友'),
              Tab(icon: Icon(Icons.chat_bubble_outline), text: '消息'),
              Tab(icon: Icon(Icons.share_outlined), text: '笔记分享'),
            ],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  if (_error != null)
                    MaterialBanner(
                      content: Text(_error!),
                      actions: [
                        TextButton(
                          onPressed: _refresh,
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        _buildFriendsTab(),
                        _buildMessagesTab(),
                        _buildSharesTab(),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildFriendsTab() {
    final incoming = _requests
        .where((request) => request.toUserId == widget.currentUserId)
        .toList(growable: false);
    final outgoing = _requests
        .where((request) => request.fromUserId == widget.currentUserId)
        .toList(growable: false);
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('允许通过用户名或邮箱发现我'),
            subtitle: const Text('关闭后，其他用户无法搜索或向你发送好友申请。'),
            value: _searchable,
            onChanged: (value) => _run(() async {
              await widget.api.setDiscoverable(value);
              if (mounted) {
                setState(() {
                  _searchable = value;
                  _results = const [];
                });
              }
            }),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _searchController,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              labelText: '按用户名或邮箱精确搜索',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(
                tooltip: '搜索',
                onPressed: _searching ? null : _search,
                icon: _searching
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.arrow_forward),
              ),
              border: const OutlineInputBorder(),
            ),
          ),
          if (_results.isNotEmpty) ...[
            const _SectionHeading('搜索结果'),
            for (final user in _results)
              ListTile(
                leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                title: Text(user.username),
                subtitle: const Text('邮箱不会显示给其他用户'),
                trailing: IconButton(
                  tooltip: '发送好友申请',
                  onPressed: () => _run(() async {
                    await widget.api.sendFriendRequest(user.id);
                    if (mounted) {
                      setState(() => _results = const []);
                    }
                  }),
                  icon: const Icon(Icons.person_add_alt_1),
                ),
              ),
          ],
          const _SectionHeading('收到的申请'),
          if (incoming.isEmpty) const _EmptyHint('暂无收到的好友申请。'),
          for (final request in incoming)
            ListTile(
              leading: const Icon(Icons.person_add_alt),
              title: Text(request.fromUsername),
              subtitle: const Text('等待你处理'),
              trailing: Wrap(
                spacing: 4,
                children: [
                  IconButton(
                    tooltip: '接受',
                    onPressed: () => _run(
                      () => widget.api.acceptFriendRequest(request.requestId),
                    ),
                    icon: const Icon(Icons.check_circle_outline),
                  ),
                  IconButton(
                    tooltip: '拒绝',
                    onPressed: () => _run(
                      () => widget.api.rejectFriendRequest(request.requestId),
                    ),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          if (outgoing.isNotEmpty) ...[
            const _SectionHeading('已发送的申请'),
            for (final request in outgoing)
              ListTile(
                leading: const Icon(Icons.schedule),
                title: Text(request.toUsername),
                subtitle: const Text('等待对方接受'),
                trailing: IconButton(
                  tooltip: '撤回申请',
                  onPressed: () => _run(
                    () => widget.api.cancelFriendRequest(request.requestId),
                  ),
                  icon: const Icon(Icons.undo),
                ),
              ),
          ],
          const _SectionHeading('我的好友'),
          if (_friends.isEmpty) const _EmptyHint('接受好友申请后会显示在这里。'),
          for (final friend in _friends)
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.person_outline)),
              title: Text(friend.username),
              subtitle: const Text('可以聊天，也可以向其分享指定笔记'),
              onTap: () => _openChat(friend),
              trailing: PopupMenuButton<String>(
                tooltip: '好友操作',
                onSelected: (action) async {
                  if (action == 'remove') {
                    if (await _confirm(
                      '删除好友',
                      '删除后将不能继续发送消息。已有分享授权仍按有效期或主动撤销处理。',
                    )) {
                      await _run(() => widget.api.removeFriend(friend.id));
                    }
                  } else if (action == 'block' &&
                      await _confirm('屏蔽用户', '屏蔽会删除好友关系并撤销双方现有分享。')) {
                    await _run(() => widget.api.block(friend.id));
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'remove', child: Text('删除好友')),
                  PopupMenuItem(value: 'block', child: Text('屏蔽用户')),
                ],
              ),
            ),
          if (_blocks.isNotEmpty) ...[
            const _SectionHeading('已屏蔽用户'),
            for (final block in _blocks)
              ListTile(
                leading: const Icon(Icons.block),
                title: Text(block.username),
                trailing: TextButton(
                  onPressed: () => _run(() => widget.api.unblock(block.userId)),
                  child: const Text('解除屏蔽'),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildMessagesTab() {
    return RefreshIndicator(
      onRefresh: _refresh,
      child: _conversations.isEmpty
          ? ListView(
              children: const [
                SizedBox(height: 120),
                _EmptyHint('还没有聊天。先添加好友即可开始一对一聊天。'),
              ],
            )
          : ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: _conversations.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final conversation = _conversations[index];
                return ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.person)),
                  title: Text(conversation.friendUsername),
                  subtitle: Text(conversation.lastMessage ?? '开始聊天'),
                  trailing: conversation.unreadCount == 0
                      ? null
                      : Badge(
                          label: Text('${conversation.unreadCount}'),
                          child: const Icon(Icons.chat_bubble_outline),
                        ),
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => SocialChatPage(
                          api: widget.api,
                          currentUserId: widget.currentUserId,
                          conversation: conversation,
                        ),
                      ),
                    );
                    await _refresh();
                  },
                );
              },
            ),
    );
  }

  Widget _buildSharesTab() {
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          const _SectionHeading('分享给我的'),
          if (_receivedShares.isEmpty) const _EmptyHint('目前没有收到有效的笔记分享。'),
          for (final share in _receivedShares)
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: Text(share.noteTitle),
              subtitle: Text(
                '来自 ${share.ownerUsername} · ${_dateLabel(share.noteUpdatedAt, prefix: '笔记更新于')}'
                '${_dateLabel(share.expiresAt, prefix: ' · 授权截止')}',
              ),
              onTap: () => _openSharedNote(share),
            ),
          const _SectionHeading('我分享的'),
          if (_sentShares.isEmpty) const _EmptyHint('还没有分享笔记。'),
          for (final share in _sentShares)
            ListTile(
              leading: Icon(
                share.active ? Icons.share_outlined : Icons.link_off,
              ),
              title: Text(share.noteTitle),
              subtitle: Text(
                '分享给 ${share.recipientUsername} · ${share.active ? _dateLabel(share.expiresAt, prefix: '有效至') : '已失效'}',
              ),
              trailing: share.active
                  ? IconButton(
                      tooltip: '撤销分享',
                      onPressed: () async {
                        if (await _confirm(
                          '撤销分享',
                          '对方后续将无法再从服务器读取这篇笔记。已保存的离线副本无法远程删除。',
                        )) {
                          await _run(
                            () => widget.api.revokeShare(share.shareId),
                          );
                        }
                      },
                      icon: const Icon(Icons.link_off),
                    )
                  : null,
            ),
        ],
      ),
    );
  }
}

class SocialChatPage extends StatefulWidget {
  const SocialChatPage({
    required this.api,
    required this.currentUserId,
    required this.conversation,
    super.key,
  });

  final SocialApi api;
  final String currentUserId;
  final SocialConversation conversation;

  @override
  State<SocialChatPage> createState() => _SocialChatPageState();
}

class _SocialChatPageState extends State<SocialChatPage> {
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();
  List<SocialMessage> _messages = const [];
  StreamSubscription<dynamic>? _socketSubscription;
  WebSocket? _socket;
  Timer? _reconnectTimer;
  bool _loading = true;
  bool _sending = false;
  bool _hasMore = false;
  bool _connecting = false;
  bool _disposed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadInitial());
    unawaited(_connectRealtime());
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    unawaited(_socketSubscription?.cancel());
    unawaited(_socket?.close());
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    try {
      final page = await widget.api.messages(
        widget.conversation.conversationId,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _messages = page.messages;
        _hasMore = page.hasMore;
        _loading = false;
      });
      await _markRead();
      _scrollToEnd();
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = error.toString();
        });
      }
    }
  }

  Future<void> _loadLatest() async {
    final page = await widget.api.messages(widget.conversation.conversationId);
    if (!mounted) {
      return;
    }
    setState(() {
      _messages = _mergeMessages(_messages, page.messages);
      _hasMore = page.hasMore;
    });
    await _markRead();
    _scrollToEnd();
  }

  Future<void> _loadOlder() async {
    if (_messages.isEmpty || !_hasMore) {
      return;
    }
    try {
      final page = await widget.api.messages(
        widget.conversation.conversationId,
        beforeSequence: _messages.first.sequence,
      );
      if (mounted) {
        setState(() {
          _messages = _mergeMessages(page.messages, _messages);
          _hasMore = page.hasMore;
        });
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _connectRealtime() async {
    if (_connecting || _disposed) {
      return;
    }
    _connecting = true;
    try {
      final socket = await widget.api.connectRealtime();
      if (_disposed) {
        await socket.close();
        return;
      }
      _socket = socket;
      _socketSubscription = socket.listen(
        _handleRealtimeEvent,
        onError: (_) => _scheduleReconnect(),
        onDone: _scheduleReconnect,
        cancelOnError: true,
      );
      await _loadLatest();
    } catch (_) {
      _scheduleReconnect();
    } finally {
      _connecting = false;
    }
  }

  void _scheduleReconnect() {
    if (_disposed || _reconnectTimer?.isActive == true) {
      return;
    }
    _socket = null;
    _reconnectTimer = Timer(const Duration(seconds: 2), () {
      unawaited(_connectRealtime());
    });
  }

  void _handleRealtimeEvent(dynamic data) {
    try {
      final decoded = jsonDecode('$data');
      if (decoded is! Map) {
        return;
      }
      final conversationId =
          '${decoded['conversationId'] ?? decoded['conversation_id'] ?? ''}';
      if (conversationId != widget.conversation.conversationId) {
        return;
      }
      final message = SocialMessage.fromJson(decoded['message']);
      _addMessage(message);
    } catch (_) {
      // Ignore malformed events; history remains available through REST.
    }
  }

  void _addMessage(SocialMessage message) {
    if (!mounted ||
        _messages.any(
          (item) =>
              item.messageId == message.messageId ||
              item.clientMessageId == message.clientMessageId ||
              item.sequence == message.sequence,
        )) {
      return;
    }
    setState(() {
      _messages = _mergeMessages(_messages, [message]);
    });
    unawaited(_markRead());
    _scrollToEnd();
  }

  Future<void> _markRead() async {
    if (_messages.isEmpty) {
      return;
    }
    try {
      await widget.api.markRead(
        widget.conversation.conversationId,
        _messages.last.sequence,
      );
    } catch (_) {
      // The message is already persisted and can be marked read on next refresh.
    }
  }

  Future<void> _send() async {
    final body = _messageController.text.trim();
    if (body.isEmpty || _sending) {
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final message = await widget.api.sendMessage(
        widget.conversation.conversationId,
        clientMessageId: _newUuid(),
        body: body,
      );
      if (mounted) {
        _messageController.clear();
        _addMessage(message);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _sending = false);
      }
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.conversation.friendUsername),
        actions: [
          IconButton(
            tooltip: '重新加载历史',
            onPressed: _loadLatest,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_error != null)
            MaterialBanner(
              content: Text(_error!),
              actions: [
                TextButton(onPressed: _loadLatest, child: const Text('重试')),
              ],
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (_hasMore)
                        Center(
                          child: TextButton(
                            onPressed: _loadOlder,
                            child: const Text('加载更早消息'),
                          ),
                        ),
                      if (_messages.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 32),
                          child: _EmptyHint('发送第一条消息，开始聊天。'),
                        ),
                      for (final message in _messages)
                        _MessageBubble(
                          message: message,
                          isMine: message.senderId == widget.currentUserId,
                        ),
                    ],
                  ),
          ),
          const Divider(height: 1),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _messageController,
                      minLines: 1,
                      maxLines: 5,
                      maxLength: 4000,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: const InputDecoration(
                        hintText: '输入消息',
                        counterText: '',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: '发送',
                    onPressed: _sending ? null : _send,
                    icon: _sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message, required this.isMine});

  final SocialMessage message;
  final bool isMine;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Card(
          color: isMine ? colors.primaryContainer : colors.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: SelectableText(message.body),
                ),
                if (message.createdAt != null)
                  Text(
                    _dateLabel(message.createdAt),
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SocialSharedNotePage extends StatefulWidget {
  const SocialSharedNotePage({
    required this.api,
    required this.share,
    super.key,
  });

  final SocialApi api;
  final SocialShare share;

  @override
  State<SocialSharedNotePage> createState() => _SocialSharedNotePageState();
}

class _SocialSharedNotePageState extends State<SocialSharedNotePage> {
  late Future<SharedNote> _noteFuture;

  @override
  void initState() {
    super.initState();
    _noteFuture = widget.api.sharedNote(widget.share.shareId);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.share.noteTitle)),
      body: FutureBuilder<SharedNote>(
        future: _noteFuture,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('无法读取分享：${snapshot.error}'),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => setState(
                        () => _noteFuture = widget.api.sharedNote(
                          widget.share.shareId,
                        ),
                      ),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
            );
          }
          final note = snapshot.data;
          if (note == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                note.title,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                '来自 ${note.ownerUsername} · ${_dateLabel(note.updatedAt, prefix: '笔记更新于')}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (note.updatedSinceLastView) ...[
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.update),
                    title: Text('该笔记在你上次查看后更新，当前版本为第 ${note.revision} 版。'),
                  ),
                ),
              ],
              Text(
                _dateLabel(note.expiresAt, prefix: '分享授权截止'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const Divider(height: 32),
              MarkdownBody(
                data: note.contentMarkdown,
                blockSyntaxes: markdownMathBlockSyntaxes,
                inlineSyntaxes: markdownMathInlineSyntaxes,
                builders: markdownMathBuilders,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 8),
    child: Text(
      label,
      style: Theme.of(context).textTheme.titleMedium
          ?.copyWith(fontWeight: FontWeight.w700),
    ),
  );
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
    child: Text(
      label,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.bodyMedium,
    ),
  );
}

List<SocialMessage> _mergeMessages(
  List<SocialMessage> first,
  List<SocialMessage> second,
) {
  final unique = <String, SocialMessage>{};
  for (final message in [...first, ...second]) {
    unique[message.messageId] = message;
  }
  final messages = unique.values.toList()
    ..sort((left, right) => left.sequence.compareTo(right.sequence));
  return messages;
}

String _newUuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((value) => value.toRadixString(16).padLeft(2, '0'));
  final value = hex.join();
  return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
      '${value.substring(12, 16)}-${value.substring(16, 20)}-'
      '${value.substring(20)}';
}

String _dateLabel(DateTime? date, {String prefix = ''}) {
  if (date == null) {
    return prefix.isEmpty ? '' : '$prefix 未知';
  }
  final local = date.toLocal();
  final value =
      '${local.year.toString().padLeft(4, '0')}-'
      '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')}';
  return prefix.isEmpty ? value : '$prefix $value';
}
