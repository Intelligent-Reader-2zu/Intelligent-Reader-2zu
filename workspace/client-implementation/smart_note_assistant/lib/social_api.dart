import 'dart:io';

import 'api_config.dart';
import 'auth_api.dart';

Map<String, dynamic> _asMap(Object? value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    return value.map((key, value) => MapEntry('$key', value));
  }
  throw const FormatException('社交服务返回的数据格式不正确。');
}

String _string(Object? value) => value == null ? '' : '$value';

DateTime? _date(Object? value) {
  final text = _string(value);
  return text.isEmpty ? null : DateTime.tryParse(text);
}

class SocialUser {
  const SocialUser({required this.id, required this.username});

  final String id;
  final String username;

  factory SocialUser.fromJson(Object? json) {
    final map = _asMap(json);
    return SocialUser(
      id: _string(map['id']),
      username: _string(map['username']),
    );
  }
}

class SocialFriend extends SocialUser {
  const SocialFriend({
    required super.id,
    required super.username,
    this.friendsSince,
  });

  final DateTime? friendsSince;

  factory SocialFriend.fromJson(Object? json) {
    final map = _asMap(json);
    return SocialFriend(
      id: _string(map['id']),
      username: _string(map['username']),
      friendsSince: _date(map['friends_since']),
    );
  }
}

class SocialFriendRequest {
  const SocialFriendRequest({
    required this.requestId,
    required this.fromUserId,
    required this.fromUsername,
    required this.toUserId,
    required this.toUsername,
    required this.status,
    this.createdAt,
  });

  final String requestId;
  final String fromUserId;
  final String fromUsername;
  final String toUserId;
  final String toUsername;
  final String status;
  final DateTime? createdAt;

  factory SocialFriendRequest.fromJson(Object? json) {
    final map = _asMap(json);
    return SocialFriendRequest(
      requestId: _string(map['request_id']),
      fromUserId: _string(map['from_user_id']),
      fromUsername: _string(map['from_username']),
      toUserId: _string(map['to_user_id']),
      toUsername: _string(map['to_username']),
      status: _string(map['status']),
      createdAt: _date(map['created_at']),
    );
  }
}

class SocialBlock {
  const SocialBlock({
    required this.userId,
    required this.username,
    this.createdAt,
  });

  final String userId;
  final String username;
  final DateTime? createdAt;

  factory SocialBlock.fromJson(Object? json) {
    final map = _asMap(json);
    return SocialBlock(
      userId: _string(map['user_id']),
      username: _string(map['username']),
      createdAt: _date(map['created_at']),
    );
  }
}

class SocialShare {
  const SocialShare({
    required this.shareId,
    required this.ownerUserId,
    required this.ownerUsername,
    required this.recipientUserId,
    required this.recipientUsername,
    required this.noteId,
    required this.noteTitle,
    required this.active,
    this.createdAt,
    this.expiresAt,
    this.noteUpdatedAt,
  });

  final String shareId;
  final String ownerUserId;
  final String ownerUsername;
  final String recipientUserId;
  final String recipientUsername;
  final String noteId;
  final String noteTitle;
  final bool active;
  final DateTime? createdAt;
  final DateTime? expiresAt;
  final DateTime? noteUpdatedAt;

  factory SocialShare.fromJson(Object? json) {
    final map = _asMap(json);
    return SocialShare(
      shareId: _string(map['share_id']),
      ownerUserId: _string(map['owner_user_id']),
      ownerUsername: _string(map['owner_username']),
      recipientUserId: _string(map['recipient_user_id']),
      recipientUsername: _string(map['recipient_username']),
      noteId: _string(map['note_id']),
      noteTitle: _string(map['note_title']).isEmpty
          ? '（笔记已删除）'
          : _string(map['note_title']),
      active: map['active'] == true,
      createdAt: _date(map['created_at']),
      expiresAt: _date(map['expires_at']),
      noteUpdatedAt: _date(map['note_updated_at']),
    );
  }
}

class SharedNote {
  const SharedNote({
    required this.shareId,
    required this.ownerUserId,
    required this.ownerUsername,
    required this.noteId,
    required this.title,
    required this.contentMarkdown,
    required this.revision,
    required this.updatedAt,
    required this.expiresAt,
    required this.updatedSinceLastView,
  });

  final String shareId;
  final String ownerUserId;
  final String ownerUsername;
  final String noteId;
  final String title;
  final String contentMarkdown;
  final int revision;
  final DateTime? updatedAt;
  final DateTime? expiresAt;
  final bool updatedSinceLastView;

  factory SharedNote.fromJson(Object? json) {
    final map = _asMap(json);
    return SharedNote(
      shareId: _string(map['share_id']),
      ownerUserId: _string(map['owner_user_id']),
      ownerUsername: _string(map['owner_username']),
      noteId: _string(map['note_id']),
      title: _string(map['title']),
      contentMarkdown: _string(map['content_markdown']),
      revision: int.tryParse(_string(map['revision'])) ?? 0,
      updatedAt: _date(map['updated_at']),
      expiresAt: _date(map['expires_at']),
      updatedSinceLastView: map['updated_since_last_view'] == true,
    );
  }
}

class SocialConversation {
  const SocialConversation({
    required this.conversationId,
    required this.friendId,
    required this.friendUsername,
    required this.lastSequence,
    required this.unreadCount,
    this.lastMessage,
    this.lastMessageAt,
  });

  final String conversationId;
  final String friendId;
  final String friendUsername;
  final int lastSequence;
  final int unreadCount;
  final String? lastMessage;
  final DateTime? lastMessageAt;

  factory SocialConversation.fromJson(Object? json) {
    final map = _asMap(json);
    return SocialConversation(
      conversationId: _string(map['conversation_id']),
      friendId: _string(map['friend_id']),
      friendUsername: _string(map['friend_username']),
      lastSequence: int.tryParse(_string(map['last_sequence'])) ?? 0,
      unreadCount: int.tryParse(_string(map['unread_count'])) ?? 0,
      lastMessage: map['last_message'] == null
          ? null
          : _string(map['last_message']),
      lastMessageAt: _date(map['last_message_at']),
    );
  }
}

class SocialMessage {
  const SocialMessage({
    required this.messageId,
    required this.clientMessageId,
    required this.sequence,
    required this.senderId,
    required this.body,
    this.createdAt,
  });

  final String messageId;
  final String clientMessageId;
  final int sequence;
  final String senderId;
  final String body;
  final DateTime? createdAt;

  factory SocialMessage.fromJson(Object? json) {
    final map = _asMap(json);
    return SocialMessage(
      messageId: _string(map['message_id']),
      clientMessageId: _string(map['client_message_id']),
      sequence: int.tryParse(_string(map['sequence'])) ?? 0,
      senderId: _string(map['sender_id']),
      body: _string(map['body']),
      createdAt: _date(map['created_at']),
    );
  }
}

class SocialMessagePage {
  const SocialMessagePage({
    required this.messages,
    required this.latestSequence,
    required this.hasMore,
  });

  final List<SocialMessage> messages;
  final int latestSequence;
  final bool hasMore;

  factory SocialMessagePage.fromJson(Object? json) {
    final map = _asMap(json);
    final rawMessages = map['messages'];
    return SocialMessagePage(
      messages: rawMessages is List
          ? rawMessages.map(SocialMessage.fromJson).toList(growable: false)
          : const [],
      latestSequence: int.tryParse(_string(map['latest_sequence'])) ?? 0,
      hasMore: map['has_more'] == true,
    );
  }
}

class SocialApi {
  SocialApi({required this.authApi, String? baseUrl})
    : _baseUrl = (baseUrl ?? springApiBaseUrl).replaceFirst(RegExp(r'/$'), '');

  final AuthApi authApi;
  final String _baseUrl;

  Future<Object?> _request(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
  }) {
    return authApi.authenticatedRequestTo(
      _baseUrl,
      method,
      path,
      queryParameters: query,
      body: body,
    );
  }

  Future<bool> isDiscoverable() async {
    final response = _asMap(await _request('GET', '/social/preferences/'));
    return response['searchable'] == true;
  }

  Future<void> setDiscoverable(bool searchable) async {
    await _request(
      'PUT',
      '/social/preferences/',
      body: {'searchable': searchable},
    );
  }

  Future<List<SocialUser>> searchUsers(String query) async {
    final response = await _request(
      'GET',
      '/social/users/search/',
      query: {'query': query.trim()},
    );
    return _list(response, SocialUser.fromJson);
  }

  Future<List<SocialFriend>> friends() async =>
      _list(await _request('GET', '/social/friends/'), SocialFriend.fromJson);

  Future<List<SocialFriendRequest>> friendRequests() async => _list(
    await _request('GET', '/social/friend-requests/'),
    SocialFriendRequest.fromJson,
  );

  Future<SocialFriendRequest> sendFriendRequest(String userId) async =>
      SocialFriendRequest.fromJson(
        await _request(
          'POST',
          '/social/friend-requests/',
          body: {'user_id': int.parse(userId)},
        ),
      );

  Future<void> acceptFriendRequest(String requestId) async {
    await _request('POST', '/social/friend-requests/$requestId/accept/');
  }

  Future<void> rejectFriendRequest(String requestId) async {
    await _request('POST', '/social/friend-requests/$requestId/reject/');
  }

  Future<void> cancelFriendRequest(String requestId) async {
    await _request('POST', '/social/friend-requests/$requestId/cancel/');
  }

  Future<void> removeFriend(String userId) async {
    await _request('DELETE', '/social/friends/$userId/');
  }

  Future<List<SocialBlock>> blocks() async =>
      _list(await _request('GET', '/social/blocks/'), SocialBlock.fromJson);

  Future<void> block(String userId) async {
    await _request('POST', '/social/blocks/$userId/');
  }

  Future<void> unblock(String userId) async {
    await _request('DELETE', '/social/blocks/$userId/');
  }

  Future<SocialConversation> createConversation(String friendId) async =>
      SocialConversation.fromJson(
        await _request(
          'POST',
          '/social/conversations/',
          body: {'friend_id': int.parse(friendId)},
        ),
      );

  Future<List<SocialConversation>> conversations() async => _list(
    await _request('GET', '/social/conversations/'),
    SocialConversation.fromJson,
  );

  Future<SocialMessagePage> messages(
    String conversationId, {
    int beforeSequence = 0,
    int limit = 50,
  }) async => SocialMessagePage.fromJson(
    await _request(
      'GET',
      '/social/conversations/$conversationId/messages/',
      query: {'before_sequence': '$beforeSequence', 'limit': '$limit'},
    ),
  );

  Future<SocialMessage> sendMessage(
    String conversationId, {
    required String clientMessageId,
    required String body,
  }) async => SocialMessage.fromJson(
    await _request(
      'POST',
      '/social/conversations/$conversationId/messages/',
      body: {'client_message_id': clientMessageId, 'body': body},
    ),
  );

  Future<void> markRead(String conversationId, int sequence) async {
    await _request(
      'PUT',
      '/social/conversations/$conversationId/read/',
      body: {'sequence': sequence},
    );
  }

  Future<SocialShare> shareNote({
    required String noteId,
    required String recipientUserId,
  }) async => SocialShare.fromJson(
    await _request(
      'POST',
      '/social/shares/',
      body: {
        'note_id': noteId,
        'recipient_user_id': int.parse(recipientUserId),
      },
    ),
  );

  Future<List<SocialShare>> sentShares() async => _list(
    await _request('GET', '/social/shares/sent/'),
    SocialShare.fromJson,
  );

  Future<List<SocialShare>> receivedShares() async => _list(
    await _request('GET', '/social/shares/received/'),
    SocialShare.fromJson,
  );

  Future<SharedNote> sharedNote(String shareId) async => SharedNote.fromJson(
    await _request('GET', '/social/shares/$shareId/note/'),
  );

  Future<void> revokeShare(String shareId) async {
    await _request('DELETE', '/social/shares/$shareId/');
  }

  Future<WebSocket> connectRealtime() async {
    await isDiscoverable();
    final base = Uri.parse(_baseUrl);
    final uri = Uri(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: '/api/v1/social/ws/',
    );
    return authApi.openAuthenticatedWebSocket(uri);
  }

  List<T> _list<T>(Object? value, T Function(Object?) decode) {
    if (value is! List) {
      throw const FormatException('社交服务返回的列表格式不正确。');
    }
    return value.map(decode).toList(growable: false);
  }
}
