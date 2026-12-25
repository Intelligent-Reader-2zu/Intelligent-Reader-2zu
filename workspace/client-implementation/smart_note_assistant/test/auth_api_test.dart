import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_note_assistant/auth_api.dart';

void main() {
  group('AuthApi', () {
    if (Platform.isLinux) {
      test(
        'uses session-only tokens without Secret Service on Linux',
        () async {
          final client = MockClient((request) async {
            if (request.url.path == '/api/v1/auth/token/') {
              return http.Response(
                jsonEncode({'access': 'access-1', 'refresh': 'refresh-1'}),
                200,
              );
            }
            if (request.url.path == '/api/v1/auth/me/') {
              return http.Response(
                jsonEncode({
                  'id': 7,
                  'username': 'alice',
                  'email': 'alice@example.test',
                  'date_joined': '2026-11-26T10:00:00Z',
                }),
                200,
              );
            }
            return http.Response('Not found', 404);
          });
          final api = AuthApi(client: client, baseUrl: 'http://api.test');

          final user = await api.login(
            username: 'alice',
            password: 'not-logged',
            rememberMe: true,
          );

          expect(user.username, 'alice');
          api.close();
        },
      );
    }

    test('secure token store persists only when requested', () async {
      final previousPlatform = FlutterSecureStoragePlatform.instance;
      final platform = TestFlutterSecureStoragePlatform({});
      FlutterSecureStoragePlatform.instance = platform;
      addTearDown(() {
        FlutterSecureStoragePlatform.instance = previousPlatform;
      });

      final remembered = const AuthTokens(
        access: 'saved-access',
        refresh: 'saved-refresh',
      );
      final firstStore = SecureAuthTokenStore();
      await firstStore.writeWithRemember(remembered, rememberMe: true);

      final nextLaunchStore = SecureAuthTokenStore();
      expect(await nextLaunchStore.read(), remembered);

      const temporary = AuthTokens(
        access: 'temporary-access',
        refresh: 'temporary-refresh',
      );
      await nextLaunchStore.writeWithRemember(temporary, rememberMe: false);
      expect(platform.data, isEmpty);
      expect(await nextLaunchStore.read(), temporary);

      await nextLaunchStore.clear();
      expect(await nextLaunchStore.read(), isNull);
    });

    test(
      'passes the remember-session choice to a persistent token store',
      () async {
        final tokenStore = _RememberableMemoryAuthTokenStore();
        final client = MockClient((request) async {
          if (request.url.path == '/api/v1/auth/token/') {
            return http.Response(
              jsonEncode({'access': 'access-1', 'refresh': 'refresh-1'}),
              200,
            );
          }
          if (request.url.path == '/api/v1/auth/me/') {
            return http.Response(
              jsonEncode({
                'id': 7,
                'username': 'alice',
                'email': 'alice@example.test',
                'date_joined': '2026-11-26T10:00:00Z',
              }),
              200,
            );
          }
          return http.Response('Not found', 404);
        });
        final api = AuthApi(
          client: client,
          tokenStore: tokenStore,
          baseUrl: 'http://api.test',
        );

        await api.login(
          username: 'alice',
          password: 'not-logged',
          rememberMe: true,
        );

        expect(tokenStore.rememberMe, isTrue);
        expect(
          tokenStore.tokens,
          const AuthTokens(access: 'access-1', refresh: 'refresh-1'),
        );
        api.close();
      },
    );

    test('login stores tokens and loads the current account', () async {
      final tokenStore = MemoryAuthTokenStore();
      final client = MockClient((request) async {
        if (request.url.path == '/api/v1/auth/token/') {
          expect(request.method, 'POST');
          expect(jsonDecode(request.body), {
            'username': 'alice',
            'password': 'not-logged',
          });
          return http.Response(
            jsonEncode({'access': 'access-1', 'refresh': 'refresh-1'}),
            200,
          );
        }
        if (request.url.path == '/api/v1/auth/me/') {
          expect(request.headers['authorization'], 'Bearer access-1');
          return http.Response(
            jsonEncode({
              'id': 7,
              'username': 'alice',
              'email': 'alice@example.test',
              'date_joined': '2026-11-26T10:00:00Z',
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });
      final api = AuthApi(
        client: client,
        tokenStore: tokenStore,
        baseUrl: 'http://api.test',
      );

      final user = await api.login(username: 'alice', password: 'not-logged');

      expect(user.id, '7');
      expect(user.username, 'alice');
      expect(user.email, 'alice@example.test');
      expect(
        await tokenStore.read(),
        const AuthTokens(access: 'access-1', refresh: 'refresh-1'),
      );
      api.close();
    });

    test(
      'restores an expired access token by rotating the refresh token',
      () async {
        final tokenStore = MemoryAuthTokenStore();
        await tokenStore.write(
          const AuthTokens(access: 'expired', refresh: 'refresh-old'),
        );
        var currentUserRequests = 0;
        final client = MockClient((request) async {
          switch (request.url.path) {
            case '/api/v1/auth/me/':
              currentUserRequests++;
              if (currentUserRequests == 1) {
                return http.Response(
                  jsonEncode({'detail': 'token_not_valid'}),
                  401,
                );
              }
              expect(request.headers['authorization'], 'Bearer access-new');
              return http.Response(
                jsonEncode({
                  'id': 8,
                  'username': 'bob',
                  'email': 'bob@example.test',
                  'date_joined': '2026-11-26T10:00:00Z',
                }),
                200,
              );
            case '/api/v1/auth/token/refresh/':
              expect(jsonDecode(request.body), {'refresh': 'refresh-old'});
              return http.Response(
                jsonEncode({'access': 'access-new', 'refresh': 'refresh-new'}),
                200,
              );
            default:
              return http.Response('Not found', 404);
          }
        });
        final api = AuthApi(
          client: client,
          tokenStore: tokenStore,
          baseUrl: 'http://api.test',
        );

        final user = await api.restoreSession();

        expect(user?.username, 'bob');
        expect(
          await tokenStore.read(),
          const AuthTokens(access: 'access-new', refresh: 'refresh-new'),
        );
        api.close();
      },
    );

    test(
      'retries authenticated API requests with a refreshed access token',
      () async {
        final tokenStore = MemoryAuthTokenStore();
        await tokenStore.write(
          const AuthTokens(access: 'expired', refresh: 'refresh-old'),
        );
        var syncRequests = 0;
        final client = MockClient((request) async {
          switch (request.url.path) {
            case '/api/v1/sync/push/':
              syncRequests++;
              if (syncRequests == 1) {
                expect(request.headers['authorization'], 'Bearer expired');
                return http.Response(
                  jsonEncode({'detail': 'token_not_valid'}),
                  401,
                );
              }
              expect(request.headers['authorization'], 'Bearer access-new');
              return http.Response(jsonEncode({'results': []}), 200);
            case '/api/v1/auth/token/refresh/':
              expect(jsonDecode(request.body), {'refresh': 'refresh-old'});
              return http.Response(
                jsonEncode({'access': 'access-new', 'refresh': 'refresh-new'}),
                200,
              );
            default:
              return http.Response('Not found', 404);
          }
        });
        final api = AuthApi(
          client: client,
          tokenStore: tokenStore,
          baseUrl: 'http://api.test',
        );

        final response = await api.authenticatedRequest(
          'POST',
          '/sync/push/',
          body: {'operations': []},
        );

        expect(response, {'results': []});
        expect(
          await tokenStore.read(),
          const AuthTokens(access: 'access-new', refresh: 'refresh-new'),
        );
        api.close();
      },
    );

    test(
      'refreshes through Django and retries a secondary service request',
      () async {
        final tokenStore = MemoryAuthTokenStore();
        await tokenStore.write(
          const AuthTokens(access: 'expired', refresh: 'refresh-old'),
        );
        var aiRequests = 0;
        final client = MockClient((request) async {
          if (request.url.host == 'spring.test') {
            expect(request.url.path, '/api/v1/ai/notes/summary/');
            aiRequests++;
            expect(
              request.headers['authorization'],
              aiRequests == 1 ? 'Bearer expired' : 'Bearer access-new',
            );
            if (aiRequests == 1) {
              return http.Response(jsonEncode({'detail': 'expired'}), 401);
            }
            expect(jsonDecode(request.body), {
              'title': 'Research',
              'contentMarkdown': '# Body',
            });
            return http.Response(
              jsonEncode({
                'summary': 'Short summary.',
                'keywords': ['research'],
              }),
              200,
            );
          }
          if (request.url.host == 'django.test' &&
              request.url.path == '/api/v1/auth/token/refresh/') {
            expect(jsonDecode(request.body), {'refresh': 'refresh-old'});
            return http.Response(jsonEncode({'access': 'access-new'}), 200);
          }
          return http.Response('Not found', 404);
        });
        final api = AuthApi(
          client: client,
          tokenStore: tokenStore,
          baseUrl: 'http://django.test',
        );

        final result = await api.authenticatedRequestTo(
          'http://spring.test',
          'POST',
          '/ai/notes/summary/',
          body: {'title': 'Research', 'contentMarkdown': '# Body'},
        );

        expect(result, {
          'summary': 'Short summary.',
          'keywords': ['research'],
        });
        expect(aiRequests, 2);
        expect(
          await tokenStore.read(),
          const AuthTokens(access: 'access-new', refresh: 'refresh-old'),
        );
        api.close();
      },
    );

    test('register sends the server account fields', () async {
      final client = MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/api/v1/auth/register/');
        expect(jsonDecode(request.body), {
          'username': 'alice',
          'email': 'alice@example.test',
          'password': 'A-long-password-84!',
        });
        return http.Response(
          jsonEncode({
            'id': 1,
            'username': 'alice',
            'email': 'alice@example.test',
          }),
          201,
        );
      });
      final api = AuthApi(
        client: client,
        tokenStore: MemoryAuthTokenStore(),
        baseUrl: 'http://api.test',
      );

      await api.register(
        username: 'alice',
        email: 'alice@example.test',
        password: 'A-long-password-84!',
      );

      api.close();
    });
  });
}

class _RememberableMemoryAuthTokenStore implements RememberableAuthTokenStore {
  AuthTokens? tokens;
  bool? rememberMe;

  @override
  Future<void> clear() async {
    tokens = null;
  }

  @override
  Future<AuthTokens?> read() async => tokens;

  @override
  Future<void> write(AuthTokens value) async {
    tokens = value;
  }

  @override
  Future<void> writeWithRemember(
    AuthTokens value, {
    required bool rememberMe,
  }) async {
    tokens = value;
    this.rememberMe = rememberMe;
  }
}
