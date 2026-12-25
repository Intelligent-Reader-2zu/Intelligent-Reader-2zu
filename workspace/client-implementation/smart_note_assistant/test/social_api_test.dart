import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_note_assistant/auth_api.dart';
import 'package:smart_note_assistant/social_api.dart';

void main() {
  group('SocialApi', () {
    late AuthApi authApi;

    tearDown(() => authApi.close());

    test(
      'searches on Spring and parses username without exposing email',
      () async {
        final store = MemoryAuthTokenStore();
        await store.write(
          const AuthTokens(access: 'social-access', refresh: 'refresh'),
        );
        final client = MockClient((request) async {
          expect(request.url.host, 'spring.test');
          expect(request.url.path, '/api/v1/social/users/search/');
          expect(request.url.queryParameters, {'query': 'alice@example.test'});
          expect(request.headers['authorization'], 'Bearer social-access');
          return http.Response(
            jsonEncode([
              {'id': 42, 'username': 'alice'},
            ]),
            200,
          );
        });
        authApi = AuthApi(
          client: client,
          tokenStore: store,
          baseUrl: 'http://django.test',
        );
        final api = SocialApi(authApi: authApi, baseUrl: 'http://spring.test');

        final users = await api.searchUsers('  alice@example.test  ');

        expect(users, hasLength(1));
        expect(users.single.id, '42');
        expect(users.single.username, 'alice');
      },
    );

    test(
      'creates a targeted share with a note ID and recipient only',
      () async {
        final store = MemoryAuthTokenStore();
        await store.write(
          const AuthTokens(access: 'access', refresh: 'refresh'),
        );
        final client = MockClient((request) async {
          expect(request.method, 'POST');
          expect(request.url.path, '/api/v1/social/shares/');
          expect(jsonDecode(request.body), {
            'note_id': 'note-uuid',
            'recipient_user_id': 9,
          });
          return http.Response(
            jsonEncode({
              'share_id': 'share-uuid',
              'owner_user_id': 7,
              'owner_username': 'owner',
              'recipient_user_id': 9,
              'recipient_username': 'friend',
              'note_id': 'note-uuid',
              'note_title': 'Study note',
              'active': true,
              'expires_at': '2026-12-31T12:00:00Z',
            }),
            201,
          );
        });
        authApi = AuthApi(
          client: client,
          tokenStore: store,
          baseUrl: 'http://django.test',
        );
        final api = SocialApi(authApi: authApi, baseUrl: 'http://spring.test');

        final share = await api.shareNote(
          noteId: 'note-uuid',
          recipientUserId: '9',
        );

        expect(share.shareId, 'share-uuid');
        expect(share.recipientUsername, 'friend');
        expect(share.active, isTrue);
      },
    );

    test('parses persisted message history and sequence cursor', () async {
      final store = MemoryAuthTokenStore();
      await store.write(const AuthTokens(access: 'access', refresh: 'refresh'));
      final client = MockClient((request) async {
        expect(request.url.queryParameters, {
          'before_sequence': '0',
          'limit': '50',
        });
        return http.Response(
          jsonEncode({
            'conversation_id': 'conversation-id',
            'messages': [
              {
                'message_id': 'message-id',
                'client_message_id': 'client-id',
                'sequence': 3,
                'sender_id': 7,
                'body': 'hello',
                'created_at': '2026-12-02T10:00:00Z',
              },
            ],
            'latest_sequence': 3,
            'has_more': false,
          }),
          200,
        );
      });
      authApi = AuthApi(
        client: client,
        tokenStore: store,
        baseUrl: 'http://django.test',
      );
      final api = SocialApi(authApi: authApi, baseUrl: 'http://spring.test');

      final page = await api.messages('conversation-id');

      expect(page.latestSequence, 3);
      expect(page.messages.single.body, 'hello');
      expect(page.messages.single.senderId, '7');
      expect(page.hasMore, isFalse);
    });

    test('parses a shared-note update since the recipient last viewed it', () {
      final note = SharedNote.fromJson({
        'share_id': 'share-id',
        'owner_user_id': 7,
        'owner_username': 'owner',
        'note_id': 'note-id',
        'title': 'Study note',
        'content_markdown': '# Latest',
        'revision': 4,
        'updated_at': '2026-12-02T10:00:00Z',
        'expires_at': '2026-12-31T10:00:00Z',
        'updated_since_last_view': true,
      });

      expect(note.revision, 4);
      expect(note.updatedSinceLastView, isTrue);
    });
  });
}
