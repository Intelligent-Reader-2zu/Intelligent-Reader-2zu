import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'api_config.dart';

class AuthApiException implements Exception {
  const AuthApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class AuthTokens {
  const AuthTokens({required this.access, required this.refresh});

  final String access;
  final String refresh;

  @override
  bool operator ==(Object other) =>
      other is AuthTokens && other.access == access && other.refresh == refresh;

  @override
  int get hashCode => Object.hash(access, refresh);
}

abstract interface class AuthTokenStore {
  Future<AuthTokens?> read();
  Future<void> write(AuthTokens tokens);
  Future<void> clear();
}

abstract interface class RememberableAuthTokenStore implements AuthTokenStore {
  Future<void> writeWithRemember(AuthTokens tokens, {required bool rememberMe});
}

class MemoryAuthTokenStore implements AuthTokenStore {
  AuthTokens? _tokens;

  @override
  Future<AuthTokens?> read() async => _tokens;

  @override
  Future<void> write(AuthTokens tokens) async {
    _tokens = tokens;
  }

  @override
  Future<void> clear() async {
    _tokens = null;
  }
}

class SecureAuthTokenStore implements RememberableAuthTokenStore {
  SecureAuthTokenStore({this.storage = const FlutterSecureStorage()});

  static const _accessKey = 'auth.access';
  static const _refreshKey = 'auth.refresh';

  final FlutterSecureStorage storage;
  AuthTokens? _sessionTokens;

  @override
  Future<AuthTokens?> read() async {
    final sessionTokens = _sessionTokens;
    if (sessionTokens != null) {
      return sessionTokens;
    }
    final access = await storage.read(key: _accessKey);
    final refresh = await storage.read(key: _refreshKey);
    if (access == null || refresh == null) {
      if (access != null || refresh != null) {
        await clear();
      }
      return null;
    }
    return _sessionTokens = AuthTokens(access: access, refresh: refresh);
  }

  @override
  Future<void> write(AuthTokens tokens) =>
      writeWithRemember(tokens, rememberMe: true);

  @override
  Future<void> writeWithRemember(
    AuthTokens tokens, {
    required bool rememberMe,
  }) async {
    if (!rememberMe) {
      await _clearStoredTokens();
      _sessionTokens = tokens;
      return;
    }
    try {
      await storage.write(key: _accessKey, value: tokens.access);
      await storage.write(key: _refreshKey, value: tokens.refresh);
      _sessionTokens = tokens;
    } catch (_) {
      _sessionTokens = null;
      await _clearStoredTokens();
      rethrow;
    }
  }

  @override
  Future<void> clear() async {
    _sessionTokens = null;
    await _clearStoredTokens();
  }

  Future<void> _clearStoredTokens() async {
    await storage.delete(key: _accessKey);
    await storage.delete(key: _refreshKey);
  }
}

AuthTokenStore _defaultAuthTokenStore() {
  // WSL does not always have an interactive Secret Service session.
  if (Platform.isLinux) {
    return MemoryAuthTokenStore();
  }
  return SecureAuthTokenStore();
}

class AuthUser {
  const AuthUser({
    required this.id,
    required this.username,
    required this.email,
    required this.dateJoined,
  });

  final String id;
  final String username;
  final String email;
  final String dateJoined;

  factory AuthUser.fromJson(Map<String, dynamic> json) {
    return AuthUser(
      id: '${json['id'] ?? ''}',
      username: '${json['username'] ?? ''}',
      email: '${json['email'] ?? ''}',
      dateJoined: '${json['date_joined'] ?? ''}',
    );
  }
}

class AuthApi {
  AuthApi({http.Client? client, AuthTokenStore? tokenStore, String? baseUrl})
    : _client = client ?? http.Client(),
      _tokenStore = tokenStore ?? _defaultAuthTokenStore(),
      _baseUrl = (baseUrl ?? apiBaseUrl).replaceFirst(RegExp(r'/$'), '');

  final http.Client _client;
  final AuthTokenStore _tokenStore;
  final String _baseUrl;
  bool _rememberSession = false;

  Future<void> register({
    required String username,
    required String email,
    required String password,
  }) async {
    await _request(
      'POST',
      '/auth/register/',
      body: {'username': username, 'email': email, 'password': password},
    );
  }

  Future<AuthUser> login({
    required String username,
    required String password,
    bool rememberMe = false,
  }) async {
    final result = await _request(
      'POST',
      '/auth/token/',
      body: {'username': username, 'password': password},
    );
    if (result is! Map<String, dynamic> ||
        result['access'] is! String ||
        result['refresh'] is! String) {
      throw const AuthApiException('服务器返回的登录令牌格式不正确。');
    }

    _rememberSession = rememberMe;
    await _writeTokens(
      AuthTokens(access: result['access'], refresh: result['refresh']),
      rememberMe: rememberMe,
    );
    try {
      return await currentUser();
    } catch (_) {
      await _tokenStore.clear();
      rethrow;
    }
  }

  Future<AuthUser?> restoreSession() async {
    final tokens = await _tokenStore.read();
    if (tokens == null) {
      return null;
    }
    _rememberSession = true;

    try {
      return await _fetchCurrentUser(tokens.access);
    } on AuthApiException catch (error) {
      if (error.statusCode != 401) {
        rethrow;
      }
    }

    await _refreshTokens();
    final refreshed = await _tokenStore.read();
    if (refreshed == null) {
      return null;
    }
    return _fetchCurrentUser(refreshed.access);
  }

  Future<AuthUser> currentUser() async {
    final tokens = await _tokenStore.read();
    if (tokens == null) {
      throw const AuthApiException('请先登录。');
    }

    try {
      return await _fetchCurrentUser(tokens.access);
    } on AuthApiException catch (error) {
      if (error.statusCode != 401) {
        rethrow;
      }
    }

    await _refreshTokens();
    final refreshed = await _tokenStore.read();
    if (refreshed == null) {
      throw const AuthApiException('登录状态已失效，请重新登录。');
    }
    return _fetchCurrentUser(refreshed.access);
  }

  Future<void> logout() async {
    final tokens = await _tokenStore.read();
    if (tokens == null) {
      return;
    }

    try {
      try {
        await _request(
          'POST',
          '/auth/logout/',
          body: {'refresh': tokens.refresh},
          accessToken: tokens.access,
        );
      } on AuthApiException catch (error) {
        if (error.statusCode != 401) {
          rethrow;
        }

        await _refreshTokens();
        final refreshed = await _tokenStore.read();
        if (refreshed == null) {
          return;
        }
        await _request(
          'POST',
          '/auth/logout/',
          body: {'refresh': refreshed.refresh},
          accessToken: refreshed.access,
        );
      }
    } finally {
      await _tokenStore.clear();
    }
  }

  Future<Object?> authenticatedRequest(
    String method,
    String path, {
    Map<String, String>? queryParameters,
    Map<String, Object?>? body,
  }) {
    return authenticatedRequestTo(
      _baseUrl,
      method,
      path,
      queryParameters: queryParameters,
      body: body,
    );
  }

  Future<Object?> authenticatedRequestTo(
    String serviceBaseUrl,
    String method,
    String path, {
    Map<String, String>? queryParameters,
    Map<String, Object?>? body,
  }) async {
    final normalizedBaseUrl = serviceBaseUrl.replaceFirst(RegExp(r'/$'), '');
    final tokens = await _tokenStore.read();
    if (tokens == null) {
      throw const AuthApiException('请先登录。');
    }

    try {
      return await _request(
        method,
        path,
        queryParameters: queryParameters,
        body: body,
        accessToken: tokens.access,
        baseUrl: normalizedBaseUrl,
      );
    } on AuthApiException catch (error) {
      if (error.statusCode != 401) {
        rethrow;
      }
    }

    await _refreshTokens();
    final refreshed = await _tokenStore.read();
    if (refreshed == null) {
      throw const AuthApiException('登录状态已失效，请重新登录。');
    }
    return _request(
      method,
      path,
      queryParameters: queryParameters,
      body: body,
      accessToken: refreshed.access,
      baseUrl: normalizedBaseUrl,
    );
  }

  Future<WebSocket> openAuthenticatedWebSocket(Uri uri) async {
    final tokens = await _tokenStore.read();
    if (tokens == null) {
      throw const AuthApiException('请先登录。');
    }
    return WebSocket.connect(
      uri.toString(),
      headers: {'Authorization': 'Bearer ${tokens.access}'},
    );
  }

  Future<AuthUser> _fetchCurrentUser(String accessToken) async {
    final result = await _request('GET', '/auth/me/', accessToken: accessToken);
    if (result is! Map<String, dynamic>) {
      throw const AuthApiException('服务器返回的账号信息格式不正确。');
    }
    return AuthUser.fromJson(result);
  }

  Future<void> _refreshTokens() async {
    final tokens = await _tokenStore.read();
    if (tokens == null) {
      throw const AuthApiException('登录状态已失效，请重新登录。');
    }

    try {
      final result = await _request(
        'POST',
        '/auth/token/refresh/',
        body: {'refresh': tokens.refresh},
      );
      if (result is! Map<String, dynamic> || result['access'] is! String) {
        throw const AuthApiException('服务器返回的刷新令牌格式不正确。');
      }
      await _writeTokens(
        AuthTokens(
          access: result['access'],
          refresh: result['refresh'] is String
              ? result['refresh']
              : tokens.refresh,
        ),
        rememberMe: _rememberSession,
      );
    } on AuthApiException catch (error) {
      if (error.statusCode == 400 || error.statusCode == 401) {
        await _tokenStore.clear();
      }
      rethrow;
    }
  }

  Future<void> _writeTokens(
    AuthTokens tokens, {
    required bool rememberMe,
  }) async {
    final store = _tokenStore;
    if (store is RememberableAuthTokenStore) {
      await store.writeWithRemember(tokens, rememberMe: rememberMe);
    } else {
      await store.write(tokens);
    }
  }

  Future<Object?> _request(
    String method,
    String path, {
    Map<String, String>? queryParameters,
    Map<String, Object?>? body,
    String? accessToken,
    String? baseUrl,
  }) async {
    final requestBaseUrl = (baseUrl ?? _baseUrl).replaceFirst(
      RegExp(r'/$'),
      '',
    );
    final uri = Uri.parse('$requestBaseUrl/api/v1$path');
    final request = http.Request(
      method,
      queryParameters == null
          ? uri
          : uri.replace(queryParameters: queryParameters),
    );
    request.headers['Accept'] = 'application/json';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    if (accessToken != null) {
      request.headers['Authorization'] = 'Bearer $accessToken';
    }

    final response = await http.Response.fromStream(
      await _client.send(request),
    );

    Object? decoded;
    if (response.bodyBytes.isNotEmpty) {
      final responseBody = utf8.decode(
        response.bodyBytes,
        allowMalformed: true,
      );
      try {
        decoded = jsonDecode(responseBody);
      } on FormatException {
        decoded = responseBody;
      }
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AuthApiException(
        _errorMessage(decoded, response.statusCode),
        statusCode: response.statusCode,
      );
    }
    return decoded;
  }

  String _errorMessage(Object? payload, int statusCode) {
    if (payload is Map) {
      final detail = payload['detail'];
      if (detail is String && detail.isNotEmpty) {
        return detail;
      }
      final messages = <String>[];
      for (final entry in payload.entries) {
        final value = entry.value;
        final message = value is List
            ? value.join(' ')
            : value is Map
            ? value.entries
                  .map((item) => '${item.key}: ${item.value}')
                  .join(' ')
            : '$value';
        if (message.isNotEmpty) {
          messages.add('${entry.key}: $message');
        }
      }
      if (messages.isNotEmpty) {
        return messages.join('\n');
      }
    }
    if (payload is String && payload.isNotEmpty) {
      return payload;
    }
    return '请求失败（HTTP $statusCode）。';
  }

  void close() => _client.close();
}
