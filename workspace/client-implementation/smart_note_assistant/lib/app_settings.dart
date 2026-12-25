import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show ChangeNotifier, defaultTargetPlatform, TargetPlatform;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

enum AppThemePreset {
  light,
  dark,
  gray,
  blue,
  green;

  String get label => switch (this) {
    AppThemePreset.light => '浅色',
    AppThemePreset.dark => '深色',
    AppThemePreset.gray => '护眼灰白',
    AppThemePreset.blue => '蓝色',
    AppThemePreset.green => '绿色',
  };
}

enum MarkdownFontPreset {
  system,
  serif,
  sansSerif,
  monospace;

  String get label => switch (this) {
    MarkdownFontPreset.system => '默认系统字体',
    MarkdownFontPreset.serif => '衬线体',
    MarkdownFontPreset.sansSerif => '无衬线体',
    MarkdownFontPreset.monospace => '等宽体',
  };

  String? get family => switch (this) {
    MarkdownFontPreset.system =>
      defaultTargetPlatform == TargetPlatform.windows ? 'Segoe UI' : null,
    MarkdownFontPreset.serif =>
      defaultTargetPlatform == TargetPlatform.windows ? 'Georgia' : 'serif',
    MarkdownFontPreset.sansSerif =>
      defaultTargetPlatform == TargetPlatform.windows ? 'Arial' : 'sans-serif',
    MarkdownFontPreset.monospace =>
      defaultTargetPlatform == TargetPlatform.windows
          ? 'Consolas'
          : 'monospace',
  };
}

class AppSettings extends ChangeNotifier {
  AppSettings._({
    this._preferencesFile,
    this._theme = AppThemePreset.light,
    this._markdownFont = MarkdownFontPreset.system,
  });

  static const _themeKey = 'app_theme_preset';
  static const _markdownFontKey = 'markdown_font_preset';

  final File? _preferencesFile;
  AppThemePreset _theme;
  MarkdownFontPreset _markdownFont;
  Future<void> _pendingWrite = Future<void>.value();

  AppThemePreset get theme => _theme;
  MarkdownFontPreset get markdownFont => _markdownFont;
  String? get markdownFontFamily => _markdownFont.family;
  String get codeFontFamily => _markdownFont == MarkdownFontPreset.monospace
      ? markdownFontFamily ?? 'monospace'
      : defaultTargetPlatform == TargetPlatform.windows
      ? 'Consolas'
      : 'monospace';

  factory AppSettings.defaults() => AppSettings._();

  static Future<AppSettings> load({File? preferencesFile}) async {
    final file =
        preferencesFile ??
        File(
          p.join(
            (await getApplicationSupportDirectory()).path,
            'app_preferences.json',
          ),
        );
    Map<String, dynamic> values = {};
    try {
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) {
          values = Map<String, dynamic>.from(decoded);
        }
      }
    } on FormatException {
      values = {};
    }
    return AppSettings._(
      preferencesFile: file,
      theme: _enumFromName(
        AppThemePreset.values,
        _stringValue(values[_themeKey]),
        AppThemePreset.light,
      ),
      markdownFont: _enumFromName(
        MarkdownFontPreset.values,
        _stringValue(values[_markdownFontKey]),
        MarkdownFontPreset.system,
      ),
    );
  }

  Future<void> setTheme(AppThemePreset theme) async {
    if (_theme == theme) {
      return;
    }
    _theme = theme;
    notifyListeners();
    await _persist();
  }

  Future<void> setMarkdownFont(MarkdownFontPreset font) async {
    if (_markdownFont == font) {
      return;
    }
    _markdownFont = font;
    notifyListeners();
    await _persist();
  }

  Future<void> _persist() {
    final file = _preferencesFile;
    if (file == null) {
      return Future<void>.value();
    }
    final snapshot = jsonEncode({
      _themeKey: _theme.name,
      _markdownFontKey: _markdownFont.name,
    });
    _pendingWrite = _pendingWrite.catchError((Object _) {}).then((_) async {
      await file.parent.create(recursive: true);
      await file.writeAsString(snapshot, flush: true);
    });
    return _pendingWrite;
  }
}

String? _stringValue(Object? value) => value is String ? value : null;

T _enumFromName<T extends Enum>(List<T> values, String? name, T fallback) {
  for (final value in values) {
    if (value.name == name) {
      return value;
    }
  }
  return fallback;
}
