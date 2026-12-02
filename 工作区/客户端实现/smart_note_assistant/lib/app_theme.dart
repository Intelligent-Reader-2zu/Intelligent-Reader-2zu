import 'package:material_ui/material_ui.dart';

import 'app_settings.dart';

ThemeData buildAppTheme(AppThemePreset preset, {required bool useWindowsFont}) {
  final isDark = preset == AppThemePreset.dark;
  final seedColor = switch (preset) {
    AppThemePreset.light => const Color(0xFF287C78),
    AppThemePreset.dark => const Color(0xFF70BDB4),
    AppThemePreset.gray => const Color(0xFF68766F),
    AppThemePreset.blue => const Color(0xFF547F9E),
    AppThemePreset.green => const Color(0xFF64836A),
  };
  final scheme = ColorScheme.fromSeed(
    seedColor: seedColor,
    brightness: isDark ? Brightness.dark : Brightness.light,
  );
  final background = switch (preset) {
    AppThemePreset.light => const Color(0xFFF4F8F7),
    AppThemePreset.dark => const Color(0xFF151A19),
    AppThemePreset.gray => const Color(0xFFF2F3EF),
    AppThemePreset.blue => const Color(0xFFF1F6FA),
    AppThemePreset.green => const Color(0xFFF1F6F0),
  };

  return ThemeData(
    colorScheme: scheme,
    fontFamily: useWindowsFont ? 'SimSun' : null,
    scaffoldBackgroundColor: background,
    useMaterial3: true,
  );
}
