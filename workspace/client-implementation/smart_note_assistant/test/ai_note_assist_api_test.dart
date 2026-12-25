import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_note_assistant/ai_note_assist_api.dart';
import 'package:smart_note_assistant/auth_api.dart';

void main() {
  group('AiNoteAssistApi', () {
    test('sends the selected Markdown note and parses suggestions', () async {
      final authApi = AuthApi(
        client: MockClient((request) async {
          expect(request.method, 'POST');
          expect(request.url.host, 'spring.test');
          expect(request.url.path, '/api/v1/ai/notes/summary/');
          expect(request.headers['authorization'], 'Bearer access-token');
          expect(jsonDecode(request.body), {
            'title': 'Research',
            'contentMarkdown': '# Research\n\n**Source stays unchanged.**',
          });
          return http.Response(
            jsonEncode({
              'summary': 'A short summary.',
              'keywords': ['research', 'notes'],
            }),
            200,
          );
        }),
        tokenStore: _TokenStore(),
        baseUrl: 'http://django.test',
      );
      final api = AiNoteAssistApi(
        authApi: authApi,
        baseUrl: 'http://spring.test',
      );

      final result = await api.summarize(
        title: 'Research',
        contentMarkdown: '# Research\n\n**Source stays unchanged.**',
      );

      expect(result.summary, 'A short summary.');
      expect(result.keywords, ['research', 'notes']);
      authApi.close();
    });

    test(
      'surfaces the unconfigured provider response without fabricating output',
      () async {
        final authApi = AuthApi(
          client: MockClient(
            (_) => Future.value(
              http.Response.bytes(
                utf8.encode(jsonEncode({'detail': 'AI 模型尚未配置，暂时无法生成摘要。'})),
                503,
              ),
            ),
          ),
          tokenStore: _TokenStore(),
          baseUrl: 'http://django.test',
        );
        final api = AiNoteAssistApi(
          authApi: authApi,
          baseUrl: 'http://spring.test',
        );

        await expectLater(
          api.summarize(title: 'Research', contentMarkdown: 'Markdown body'),
          throwsA(
            isA<AuthApiException>()
                .having((error) => error.statusCode, 'statusCode', 503)
                .having(
                  (error) => error.message,
                  'message',
                  'AI 模型尚未配置，暂时无法生成摘要。',
                ),
          ),
        );
        authApi.close();
      },
    );

    test('sends an edit instruction and parses a Markdown draft', () async {
      final authApi = AuthApi(
        client: MockClient((request) async {
          expect(request.method, 'POST');
          expect(request.url.path, '/api/v1/ai/notes/edit/');
          expect(request.headers['authorization'], 'Bearer access-token');
          expect(jsonDecode(request.body), {
            'title': 'Research',
            'contentMarkdown': '# Existing note',
            'instruction': 'Fix heading levels',
          });
          return http.Response(
            jsonEncode({
              'title': 'Research notes',
              'contentMarkdown': '## Research\n\nEdited body',
            }),
            200,
          );
        }),
        tokenStore: _TokenStore(),
        baseUrl: 'http://django.test',
      );
      final api = AiNoteAssistApi(
        authApi: authApi,
        baseUrl: 'http://spring.test',
      );

      final result = await api.editNote(
        title: 'Research',
        contentMarkdown: '# Existing note',
        instruction: 'Fix heading levels',
      );

      expect(result.title, 'Research notes');
      expect(result.contentMarkdown, '## Research\n\nEdited body');
      authApi.close();
    });

    test('rejects malformed suggestion payloads', () {
      expect(
        () => AiNoteSummary.fromJson({
          'summary': '',
          'keywords': ['notes'],
        }),
        throwsA(isA<AuthApiException>()),
      );
      expect(
        () => AiNoteSummary.fromJson({
          'summary': 'A summary.',
          'keywords': ['notes', 42],
        }),
        throwsA(isA<AuthApiException>()),
      );
      expect(
        () => AiNoteEdit.fromJson({'title': '', 'contentMarkdown': 'Edited'}),
        throwsA(isA<AuthApiException>()),
      );
      expect(
        () => AiNoteEdit.fromJson({'title': 'Title', 'contentMarkdown': ''}),
        throwsA(isA<AuthApiException>()),
      );
    });
  });
}

class _TokenStore implements AuthTokenStore {
  @override
  Future<void> clear() async {}

  @override
  Future<AuthTokens?> read() async =>
      const AuthTokens(access: 'access-token', refresh: 'refresh-token');

  @override
  Future<void> write(AuthTokens tokens) async {}
}
