import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:smart_note_assistant/main.dart' as app;

const _phase = String.fromEnvironment('OFFLINE_TEST_PHASE');
const _username = String.fromEnvironment('OFFLINE_TEST_USERNAME');
const _email = String.fromEnvironment('OFFLINE_TEST_EMAIL');
const _password = String.fromEnvironment('OFFLINE_TEST_PASSWORD');
const _noteTitle = String.fromEnvironment('OFFLINE_TEST_NOTE_TITLE');
const _handshakeDir = String.fromEnvironment('OFFLINE_TEST_HANDSHAKE_DIR');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Windows app persists and resumes an offline note', (
    tester,
  ) async {
    expect(_phase, anyOf('create', 'resume'));
    expect(_username, isNotEmpty);
    expect(_password, isNotEmpty);
    expect(_noteTitle, isNotEmpty);

    await app.main();
    await _pumpUntil(tester, () => find.text('欢迎回来').evaluate().isNotEmpty);

    if (_phase == 'create') {
      await tester.tap(find.text('还没有账号？立即注册'));
      await tester.pump();
      await tester.enterText(find.byKey(const ValueKey('username')), _username);
      await tester.enterText(find.byKey(const ValueKey('email')), _email);
      await tester.enterText(find.byKey(const ValueKey('password')), _password);
      await tester.enterText(
        find.byKey(const ValueKey('confirm-password')),
        _password,
      );
      await tester.tap(find.text('注册并登录'));
    } else {
      await tester.enterText(find.byKey(const ValueKey('username')), _username);
      await tester.enterText(find.byKey(const ValueKey('password')), _password);
      await tester.tap(find.text('登录'));
    }

    await _pumpUntil(tester, () => find.text('我的账号').evaluate().isNotEmpty);

    if (_phase == 'create') {
      final handshake = Directory(_handshakeDir);
      await handshake.create(recursive: true);
      await File('${handshake.path}\\ready').writeAsString('authenticated');
      await _waitForGate(tester, File('${handshake.path}\\continue'));
    }

    await tester.tap(find.text('打开 Markdown 笔记'));
    await _pumpUntil(
      tester,
      () =>
          find.text('我的 Markdown 笔记').evaluate().isNotEmpty &&
          find.text('新建笔记').evaluate().isNotEmpty,
    );

    if (_phase == 'create') {
      await tester.tap(find.text('新建笔记').first);
      await _pumpUntil(tester, () => find.text('编辑').evaluate().isNotEmpty);
      await tester.enterText(
        find.byKey(const ValueKey('note-title')),
        _noteTitle,
      );
      await tester.enterText(
        find.byKey(const ValueKey('note-markdown')),
        'Saved while the server is offline.',
      );
      await tester.tap(find.byTooltip('保存'));
      await _pumpUntil(
        tester,
        () => find.text(_noteTitle).evaluate().isNotEmpty,
      );
    } else {
      await _pumpUntil(
       tester,
        () =>
            find.text(_noteTitle).evaluate().isNotEmpty &&
            find.byTooltip('立即同步').evaluate().isNotEmpty,
      );
    }
  });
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

Future<void> _waitForGate(WidgetTester tester, File gate) async {
  for (var attempt = 0; attempt < 600; attempt++) {
    if (await gate.exists()) {
      return;
    }
    await tester.pump(const Duration(milliseconds: 250));
  }
  fail('Timed out waiting for the external offline-test gate.');
}
