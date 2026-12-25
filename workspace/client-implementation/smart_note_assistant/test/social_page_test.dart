import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:smart_note_assistant/auth_api.dart';
import 'package:smart_note_assistant/social_api.dart';
import 'package:smart_note_assistant/social_page.dart';

void main() {
  testWidgets('shows an update notice for a newer shared note revision', (
    tester,
  ) async {
    final tokenStore = MemoryAuthTokenStore();
    await tokenStore.write(
      const AuthTokens(access: 'access', refresh: 'refresh'),
    );
    final client = MockClient((request) async {
      expect(request.url.path, '/api/v1/social/shares/share-id/note/');
      return http.Response(
        jsonEncode({
          'share_id': 'share-id',
          'owner_user_id': 7,
          'owner_username': 'alice',
          'note_id': 'note-id',
          'title': 'Study note',
          'content_markdown': '# Latest',
          'revision': 4,
          'updated_at': '2026-12-02T10:00:00Z',
          'expires_at': '2026-12-31T10:00:00Z',
          'updated_since_last_view': true,
        }),
        200,
      );
    });
    final authApi = AuthApi(
      client: client,
      tokenStore: tokenStore,
      baseUrl: 'http://django.test',
    );
    addTearDown(authApi.close);

    await tester.pumpWidget(
      MaterialApp(
        home: SocialSharedNotePage(
          api: SocialApi(authApi: authApi, baseUrl: 'http://spring.test'),
          share: const SocialShare(
            shareId: 'share-id',
            ownerUserId: '7',
            ownerUsername: 'alice',
            recipientUserId: '9',
            recipientUsername: 'bob',
            noteId: 'note-id',
            noteTitle: 'Study note',
            active: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('该笔记在你上次查看后更新'), findsOneWidget);
    expect(find.textContaining('笔记更新于'), findsOneWidget);
  });

  testWidgets('searches for a username and sends a friend request', (
    tester,
  ) async {
    final tokenStore = MemoryAuthTokenStore();
    await tokenStore.write(
      const AuthTokens(access: 'access', refresh: 'refresh'),
    );
    var friendRequestPosts = 0;
    final client = MockClient((request) async {
      switch (request.url.path) {
        case '/api/v1/social/preferences/':
          return http.Response(jsonEncode({'searchable': true}), 200);
        case '/api/v1/social/friends/':
        case '/api/v1/social/blocks/':
        case '/api/v1/social/conversations/':
        case '/api/v1/social/shares/received/':
        case '/api/v1/social/shares/sent/':
          return http.Response('[]', 200);
        case '/api/v1/social/friend-requests/':
          if (request.method == 'POST') {
            friendRequestPosts++;
            expect(jsonDecode(request.body), {'user_id': 9});
            return http.Response(
              jsonEncode({
                'request_id': 'request-id',
                'from_user_id': 7,
                'from_username': 'alice',
                'to_user_id': 9,
                'to_username': 'bob',
                'status': 'PENDING',
                'created_at': '2026-12-02T10:00:00Z',
              }),
              201,
            );
          }
          return http.Response('[]', 200);
        case '/api/v1/social/users/search/':
          expect(request.url.queryParameters['query'], 'bob');
          return http.Response(
            jsonEncode([
              {'id': 9, 'username': 'bob'},
            ]),
            200,
          );
        default:
          return http.Response('Not found', 404);
      }
    });
    final authApi = AuthApi(
      client: client,
      tokenStore: tokenStore,
      baseUrl: 'http://django.test',
    );
    addTearDown(authApi.close);

    await tester.pumpWidget(
      MaterialApp(
        home: SocialHubPage(
          api: SocialApi(authApi: authApi, baseUrl: 'http://spring.test'),
          currentUserId: '7',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('允许通过用户名或邮箱发现我'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'bob');
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();

    expect(find.text('bob'), findsNWidgets(2));
    expect(find.textContaining('@'), findsNothing);
    await tester.tap(find.byTooltip('发送好友申请'));
    await tester.pumpAndSettle();

    expect(friendRequestPosts, 1);
  });
}
