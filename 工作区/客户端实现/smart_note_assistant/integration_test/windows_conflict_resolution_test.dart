import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:smart_note_assistant/main.dart' as app;

const _phase = String.fromEnvironment('CONFLICT_TEST_PHASE');
const _username = String.fromEnvironment('CONFLICT_TEST_USERNAME');
const _password = String.fromEnvironment('CONFLICT_TEST_PASSWORD');
const _keepTitle = String.fromEnvironment('CONFLICT_KEEP_TITLE');
const _remoteTitle = String.fromEnvironment('CONFLICT_REMOTE_TITLE');
const _keepLocalBody = String.fromEnvironment('CONFLICT_KEEP_LOCAL_BODY');
const _remoteLocalBody = String.fromEnvironment('CONFLICT_REMOTE_LOCAL_BODY');
const _remoteBody = String.fromEnvironment('CONFLICT_REMOTE_BODY');
const _handshakeDir = String.fromEnvironment('CONFLICT_TEST_HANDSHAKE_DIR');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Windows app resolves note revision conflicts', (tester) async {
    expect(_phase, anyOf('prepare', 'resolve'));
    expect(_username, isNotEmpty);
    expect(_password, isNotEmpty);
    expect(_keepTitle, isNotEmpty);
    expect(_remoteTitle, isNotEmpty);

    await app.main();
    await _pumpUntil(tester, () => find.text('欢迎回来').evaluate().isNotEmpty);
    debugPrint('conflict-test: sign-in page ready');
    await tester.enterText(find.byKey(const ValueKey('username')), _username);
    await tester.enterText(find.byKey(const ValueKey('password')), _password);
    await tester.tap(find.text('登录'));
    await _pumpUntil(tester, () => find.text('我的账号').evaluate().isNotEmpty);
    debugPrint('conflict-test: signed in');
    await tester.tap(find.text('打开 Markdown 笔记'));
    await _pumpUntil(
      tester,
      () =>
          find.text('我的 Markdown 笔记').evaluate().isNotEmpty &&
          find.text('新建笔记').evaluate().isNotEmpty,
    );
    debugPrint('conflict-test: notes page ready');

    if (_phase == 'prepare') {
      await _createNote(tester, _keepTitle, 'Original keep-local version.');
      await _waitForSyncSuccess(tester);
      await _createNote(
        tester,
        _remoteTitle,
        'Original remote-choice version.',
      );
      await _waitForSyncSuccess(tester);

      final handshake = Directory(_handshakeDir);
      await handshake.create(recursive: true);
      await File('${handshake.path}\\ready').writeAsString('notes-synced');
      await _waitForGate(tester, File('${handshake.path}\\continue'));

      await _editNote(tester, _keepTitle, _keepLocalBody);
      await _editNote(tester, _remoteTitle, _remoteLocalBody);
      await tester.pump(const Duration(seconds: 2));
    } else {
      await _pumpUntil(
        tester,
        () =>
            find.text(_keepTitle).evaluate().isNotEmpty &&
            find.text(_remoteTitle).evaluate().isNotEmpty &&
            find.textContaining('同步冲突，已保留本地内容').evaluate().isNotEmpty,
      );
      debugPrint('conflict-test: conflict snapshot visible');

      if (_cardHasConflict(tester, _keepTitle)) {
        await _resolveConflict(tester, title: _keepTitle, choice: '保留本地内容');
        await _pumpUntil(
          tester,
          () =>
              find.text(_keepLocalBody).evaluate().isNotEmpty &&
              find.textContaining('同步冲突，已保留本地内容').evaluate().length == 1,
        );
        await _waitForSyncSuccess(tester);
      }

      if (_cardHasConflict(tester, _remoteTitle)) {
        await _resolveConflict(tester, title: _remoteTitle, choice: '采用云端版本');
      }
      await _pumpUntil(
        tester,
        () =>
            find.text(_remoteBody).evaluate().isNotEmpty &&
            find.textContaining('同步冲突，已保留本地内容').evaluate().isEmpty,
      );
      await _waitForSyncSuccess(tester);
      expect(find.textContaining('同步冲突，已保留本地内容'), findsNothing);
    }
  });
}

Future<void> _createNote(
  WidgetTester tester,
  String title,
  String content,
) async {
  await tester.tap(find.text('新建笔记').first);
  await _pumpUntil(
    tester,
    () => find.byKey(const ValueKey('note-title')).evaluate().isNotEmpty,
  );
  await tester.enterText(find.byKey(const ValueKey('note-title')), title);
  await tester.enterText(find.byKey(const ValueKey('note-markdown')), content);
  await tester.tap(find.byTooltip('保存'));
  await _pumpUntil(tester, () => find.text(title).evaluate().isNotEmpty);
}

Future<void> _editNote(
  WidgetTester tester,
  String title,
  String content,
) async {
  await tester.tap(find.text(title).first);
  await _pumpUntil(
    tester,
    () => find.byKey(const ValueKey('note-markdown')).evaluate().isNotEmpty,
  );
  await tester.enterText(find.byKey(const ValueKey('note-markdown')), content);
  await tester.tap(find.byTooltip('保存'));
  await _pumpUntil(
    tester,
    () =>
        find.text(title).evaluate().isNotEmpty &&
        find.text(content).evaluate().isNotEmpty,
  );
}

Future<void> _resolveConflict(
  WidgetTester tester, {
  required String title,
  required String choice,
}) async {
  debugPrint('conflict-test: opening menu for $title');
  final card = find
      .ancestor(of: find.text(title).first, matching: find.byType(Card))
      .first;
  final menu = find.descendant(of: card, matching: find.byTooltip('解决同步冲突'));
  await tester.ensureVisible(menu);
  await tester.tap(menu);
  await _pumpUntil(tester, () => find.text(choice).evaluate().isNotEmpty);
  debugPrint('conflict-test: menu option visible: $choice');
  await tester.tap(find.text(choice).last);
  await _pumpUntil(tester, () => find.text('解决同步冲突？').evaluate().isNotEmpty);
  debugPrint('conflict-test: confirmation visible: $choice');
  await tester.tap(find.text('确认').last);
  debugPrint('conflict-test: confirmed: $choice');
}

bool _cardHasConflict(WidgetTester tester, String title) {
  final card = find
      .ancestor(of: find.text(title).first, matching: find.byType(Card))
      .first;
  return find
      .descendant(of: card, matching: find.textContaining('同步冲突，已保留本地内容'))
      .evaluate()
      .isNotEmpty;
}

Future<void> _waitForSyncSuccess(WidgetTester tester) async {
  await _pumpUntil(tester, () => find.byTooltip('立即同步').evaluate().isNotEmpty);
}

Future<void> _waitForGate(WidgetTester tester, File gate) async {
  for (var attempt = 0; attempt < 600; attempt++) {
    if (await gate.exists()) {
      return;
    }
    await tester.pump(const Duration(milliseconds: 250));
  }
  fail('Timed out waiting for the external conflict-test gate.');
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() condition) async {
  for (var attempt = 0; attempt < 240; attempt++) {
    await tester.pump(const Duration(milliseconds: 250));
    if (condition()) {
      return;
    }
  }
  expect(condition(), isTrue);
}
