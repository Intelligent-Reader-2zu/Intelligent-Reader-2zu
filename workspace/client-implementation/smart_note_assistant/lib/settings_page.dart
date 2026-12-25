import 'dart:async';

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

import 'app_settings.dart';
import 'markdown_math.dart';
import 'markdown_styles.dart';

class AppSettingsPage extends StatelessWidget {
  const AppSettingsPage({required this.settings, super.key});

  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: AnimatedBuilder(
            animation: settings,
            builder: (context, _) => ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Text('外观', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                _SettingCard(
                  title: '应用主题',
                  description: '立即应用，并保存在这台设备上。',
                  child: DropdownButton<AppThemePreset>(
                    key: const ValueKey('theme-dropdown'),
                    value: settings.theme,
                    isExpanded: true,
                    items: [
                      for (final preset in AppThemePreset.values)
                        DropdownMenuItem(
                          value: preset,
                          child: Text(preset.label),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        unawaited(
                          _savePreference(
                            context,
                            () => settings.setTheme(value),
                          ),
                        );
                      }
                    },
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'Markdown 排版',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                _SettingCard(
                  title: '正文与标题字体',
                  description: '代码始终使用等宽字体；选择等宽体时，正文也使用等宽字体。',
                  child: DropdownButton<MarkdownFontPreset>(
                    key: const ValueKey('markdown-font-dropdown'),
                    value: settings.markdownFont,
                    isExpanded: true,
                    items: [
                      for (final preset in MarkdownFontPreset.values)
                        DropdownMenuItem(
                          value: preset,
                          child: Text(preset.label),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        unawaited(
                          _savePreference(
                            context,
                            () => settings.setMarkdownFont(value),
                          ),
                        );
                      }
                    },
                  ),
                ),
                const SizedBox(height: 20),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '实时预览',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        Markdown(
                          noScroll: true,
                          blockSyntaxes: markdownMathBlockSyntaxes,
                          inlineSyntaxes: markdownMathInlineSyntaxes,
                          builders: markdownMathBuilders,
                          data: r'''
# 一段 Markdown 笔记

正文和标题会应用当前字体，**强调内容**与[链接样式](https://example.com)也会清晰呈现。

行内公式：$E = mc^2$ 和 \(\frac{1}{2}\)。

$$
\sum_{i=1}^{n} i = \frac{n(n+1)}{2}
$$

- 有序组织内容
- 保持良好的行距

> 引用内容会以柔和底色突出显示。

```text
代码块始终保持等宽字体
```

| 项目 | 样式 |
| --- | --- |
| 表格 | 清晰分隔 |
''',
                          styleSheet: buildMarkdownStyleSheet(
                            context,
                            bodyFontFamily: settings.markdownFontFamily,
                            codeFontFamily: settings.codeFontFamily,
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 8),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _savePreference(
  BuildContext context,
  Future<void> Function() save,
) async {
  try {
    await save();
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('设置未能保存到本机：$error')));
    }
  }
}

class _SettingCard extends StatelessWidget {
  const _SettingCard({
    required this.title,
    required this.description,
    required this.child,
  });

  final String title;
  final String description;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              description,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}
