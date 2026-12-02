import 'dart:io';

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:smart_note_assistant/app_settings.dart';
import 'package:smart_note_assistant/app_theme.dart';
import 'package:smart_note_assistant/markdown_styles.dart';
import 'package:smart_note_assistant/settings_page.dart';

void main() {
  test('loads and persists theme and Markdown font preferences', () async {
    final directory = await Directory.systemTemp.createTemp(
      'smart-note-settings-test-',
    );
    final preferencesFile = File(p.join(directory.path, 'settings.json'));
    try {
      final settings = await AppSettings.load(preferencesFile: preferencesFile);
      expect(settings.theme, AppThemePreset.light);
      expect(settings.markdownFont, MarkdownFontPreset.system);

      await settings.setTheme(AppThemePreset.blue);
      await settings.setMarkdownFont(MarkdownFontPreset.serif);

      final reloaded = await AppSettings.load(preferencesFile: preferencesFile);
      expect(reloaded.theme, AppThemePreset.blue);
      expect(reloaded.markdownFont, MarkdownFontPreset.serif);
      settings.dispose();
      reloaded.dispose();
    } finally {
      await directory.delete(recursive: true);
    }
  });

  testWidgets('settings apply theme and font selections immediately', (
    tester,
  ) async {
    final settings = AppSettings.defaults();
    await tester.pumpWidget(
      AnimatedBuilder(
        animation: settings,
        builder: (context, _) => MaterialApp(
          theme: buildAppTheme(settings.theme, useWindowsFont: false),
          home: AppSettingsPage(settings: settings),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).theme!.brightness,
      Brightness.light,
    );

    await tester.tap(find.byKey(const ValueKey('theme-dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('深色').last);
    await tester.pumpAndSettle();

    expect(settings.theme, AppThemePreset.dark);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).theme!.brightness,
      Brightness.dark,
    );

    await tester.tap(find.byKey(const ValueKey('markdown-font-dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('等宽体').last);
    await tester.pumpAndSettle();
    expect(settings.markdownFont, MarkdownFontPreset.monospace);
    settings.dispose();
  });

  testWidgets('Markdown typography uses selected body and code fonts', (
    tester,
  ) async {
    late MarkdownStyleSheet styleSheet;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            styleSheet = buildMarkdownStyleSheet(
              context,
              bodyFontFamily: 'Georgia',
              codeFontFamily: 'Consolas',
            );
            return const SizedBox();
          },
        ),
      ),
    );

    expect(styleSheet.p?.fontFamily, 'Georgia');
    expect(styleSheet.h1?.fontFamily, 'Georgia');
    expect(styleSheet.code?.fontFamily, 'Consolas');
  });
}
