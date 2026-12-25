import 'auth_api.dart';
import 'api_config.dart';

class AiNoteEdit {
  const AiNoteEdit({required this.title, required this.contentMarkdown});

  final String title;
  final String contentMarkdown;

  factory AiNoteEdit.fromJson(Map<String, dynamic> json) {
    final title = json['title'];
    final contentMarkdown = json['contentMarkdown'];
    if (title is! String ||
        title.trim().isEmpty ||
        contentMarkdown is! String ||
        contentMarkdown.trim().isEmpty) {
      throw const AuthApiException('AI 服务返回的笔记修改格式不正确。');
    }
    return AiNoteEdit(title: title.trim(), contentMarkdown: contentMarkdown);
  }
}

class AiNoteSummary {
  const AiNoteSummary({required this.summary, required this.keywords});

  final String summary;
  final List<String> keywords;

  factory AiNoteSummary.fromJson(Map<String, dynamic> json) {
    final summary = json['summary'];
    final keywords = json['keywords'];
    if (summary is! String ||
        summary.trim().isEmpty ||
        keywords is! List ||
        keywords.any((keyword) => keyword is! String)) {
      throw const AuthApiException('AI 服务返回的摘要格式不正确。');
    }
    return AiNoteSummary(
      summary: summary.trim(),
      keywords: List<String>.unmodifiable(
        keywords.cast<String>().map((keyword) => keyword.trim()),
      ),
    );
  }
}

class AiNoteAssistApi {
  AiNoteAssistApi({required this.authApi, String? baseUrl})
    : _baseUrl = baseUrl ?? springApiBaseUrl;

  final AuthApi authApi;
  final String _baseUrl;

  Future<AiNoteSummary> summarize({
    required String title,
    required String contentMarkdown,
  }) async {
    final result = await authApi.authenticatedRequestTo(
      _baseUrl,
      'POST',
      '/ai/notes/summary/',
      body: {'title': title, 'contentMarkdown': contentMarkdown},
    );
    if (result is! Map<String, dynamic>) {
      throw const AuthApiException('AI 服务返回的摘要格式不正确。');
    }
    return AiNoteSummary.fromJson(result);
  }

  Future<AiNoteEdit> editNote({
    required String title,
    required String contentMarkdown,
    required String instruction,
  }) async {
    final result = await authApi.authenticatedRequestTo(
      _baseUrl,
      'POST',
      '/ai/notes/edit/',
      body: {
        'title': title,
        'contentMarkdown': contentMarkdown,
        'instruction': instruction,
      },
    );
    if (result is! Map<String, dynamic>) {
      throw const AuthApiException('AI 服务返回的笔记修改格式不正确。');
    }
    return AiNoteEdit.fromJson(result);
  }
}
