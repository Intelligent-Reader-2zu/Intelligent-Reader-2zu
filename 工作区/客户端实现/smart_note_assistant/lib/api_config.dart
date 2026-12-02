import 'dart:io';

const _configuredApiBaseUrl = String.fromEnvironment('API_BASE_URL');
const _configuredSpringApiBaseUrl = String.fromEnvironment(
  'SPRING_API_BASE_URL',
);

String get apiBaseUrl {
  if (_configuredApiBaseUrl.isNotEmpty) {
    return _configuredApiBaseUrl;
  }
  return Platform.isAndroid ? 'http://10.0.2.2:8000' : 'http://127.0.0.1:8000';
}

String get springApiBaseUrl {
  if (_configuredSpringApiBaseUrl.isNotEmpty) {
    return _configuredSpringApiBaseUrl;
  }
  return Platform.isAndroid ? 'http://10.0.2.2:8001' : 'http://127.0.0.1:8001';
}
