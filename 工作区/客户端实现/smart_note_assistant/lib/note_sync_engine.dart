import 'auth_api.dart';
import 'notes_repository.dart';

class NoteSyncEngine {
  NoteSyncEngine({required this.repository, required this.authApi});

  final NotesRepository repository;
  final AuthApi authApi;
  Future<void>? _activeSync;

  Future<void> sync() {
    final active = _activeSync;
    if (active != null) {
      return active;
    }
    final future = _runSync();
    _activeSync = future;
    return future.whenComplete(() => _activeSync = null);
  }

  Future<void> _runSync() async {
    await _pushPendingOperations();
    await _pullChanges();
  }

  Future<void> _pushPendingOperations() async {
    while (true) {
      final operations = await repository.pendingSyncOperations();
      if (operations.isEmpty) {
        return;
      }

      final response = await authApi.authenticatedRequest(
        'POST',
        '/sync/push/',
        body: {'operations': operations},
      );
      if (response is! Map || response['results'] is! List) {
        throw const FormatException('Invalid sync push response.');
      }
      final rawResults = response['results'] as List;
      if (rawResults.length != operations.length) {
        throw const FormatException('Sync push result count does not match.');
      }
      for (var index = 0; index < rawResults.length; index++) {
        final rawResult = rawResults[index];
        if (rawResult is! Map) {
          throw const FormatException('Invalid sync push result.');
        }
        final result = Map<String, Object?>.from(rawResult);
        if (result['operation_id'] != operations[index]['operation_id']) {
          throw const FormatException(
            'Sync push result operation ID mismatch.',
          );
        }
        await repository.recordSyncResult(operations[index], result);
      }
    }
  }

  Future<void> _pullChanges() async {
    while (true) {
      final cursor = await repository.readSyncCursor();
      final response = await authApi.authenticatedRequest(
        'GET',
        '/sync/pull/',
        queryParameters: {'cursor': '$cursor', 'limit': '100'},
      );
      if (response is! Map) {
        throw const FormatException('Invalid sync pull response.');
      }
      final payload = Map<String, Object?>.from(response);
      final nextCursor = payload['next_cursor'];
      final hasMore = payload['has_more'];
      if (nextCursor is! int || hasMore is! bool) {
        throw const FormatException('Invalid sync pull cursor.');
      }
      if (hasMore && nextCursor <= cursor) {
        throw const FormatException('Sync pull cursor did not advance.');
      }
      await repository.applySyncPage(payload);
      if (!hasMore) {
        return;
      }
    }
  }
}
