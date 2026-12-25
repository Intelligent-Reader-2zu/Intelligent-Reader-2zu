import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

MarkdownStyleSheet buildMarkdownStyleSheet(
  BuildContext context, {
  required String? bodyFontFamily,
  required String codeFontFamily,
}) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final body = (theme.textTheme.bodyLarge ?? const TextStyle(fontSize: 16))
      .copyWith(
        fontFamily: bodyFontFamily,
        color: colors.onSurface,
        height: 1.7,
      );
  final heading = theme.textTheme.headlineMedium ?? body;
  final code = TextStyle(
    fontFamily: codeFontFamily,
    fontSize: 14,
    color: colors.onSurface,
    height: 1.55,
  );

  return MarkdownStyleSheet(
    a: TextStyle(
      color: colors.primary,
      decoration: TextDecoration.underline,
      decorationColor: colors.primary.withValues(alpha: 0.55),
    ),
    p: body,
    pPadding: EdgeInsets.zero,
    code: code.copyWith(backgroundColor: colors.surfaceContainerHighest),
    h1: heading.copyWith(
      fontFamily: bodyFontFamily,
      fontWeight: FontWeight.w700,
      height: 1.3,
    ),
    h1Padding: const EdgeInsets.only(top: 8, bottom: 10),
    h2: (theme.textTheme.headlineSmall ?? heading).copyWith(
      fontFamily: bodyFontFamily,
      fontWeight: FontWeight.w700,
      height: 1.35,
    ),
    h2Padding: const EdgeInsets.only(top: 8, bottom: 8),
    h3: (theme.textTheme.titleLarge ?? heading).copyWith(
      fontFamily: bodyFontFamily,
      fontWeight: FontWeight.w700,
    ),
    h3Padding: const EdgeInsets.only(top: 6, bottom: 6),
    h4: (theme.textTheme.titleMedium ?? body).copyWith(
      fontFamily: bodyFontFamily,
      fontWeight: FontWeight.w700,
    ),
    h4Padding: const EdgeInsets.only(top: 4, bottom: 4),
    h5: (theme.textTheme.titleSmall ?? body).copyWith(
      fontFamily: bodyFontFamily,
      fontWeight: FontWeight.w700,
    ),
    h5Padding: const EdgeInsets.only(top: 4, bottom: 4),
    h6: body.copyWith(fontWeight: FontWeight.w700),
    h6Padding: const EdgeInsets.only(top: 4, bottom: 4),
    em: body.copyWith(fontStyle: FontStyle.italic),
    strong: body.copyWith(fontWeight: FontWeight.w700),
    del: body.copyWith(decoration: TextDecoration.lineThrough),
    img: body,
    checkbox: body.copyWith(color: colors.primary),
    blockSpacing: 16,
    listIndent: 28,
    listBullet: body.copyWith(color: colors.primary),
    listBulletPadding: const EdgeInsets.only(right: 4),
    blockquote: body.copyWith(color: colors.onSurfaceVariant),
    blockquotePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    blockquoteDecoration: BoxDecoration(
      color: colors.secondaryContainer.withValues(alpha: 0.42),
      border: Border(left: BorderSide(color: colors.primary, width: 3)),
      borderRadius: const BorderRadius.horizontal(right: Radius.circular(8)),
    ),
    codeblockPadding: const EdgeInsets.all(16),
    codeblockDecoration: BoxDecoration(
      color: colors.surfaceContainerHighest,
      border: Border.all(color: colors.outlineVariant),
      borderRadius: BorderRadius.circular(10),
    ),
    tableHead: body.copyWith(fontWeight: FontWeight.w700),
    tableBody: body.copyWith(height: 1.5),
    tableHeadAlign: TextAlign.center,
    tablePadding: const EdgeInsets.only(bottom: 4),
    tableBorder: TableBorder.all(color: colors.outlineVariant, width: 0.7),
    tableColumnWidth: const FlexColumnWidth(),
    tableCellsPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    tableCellsDecoration: const BoxDecoration(),
    tableHeadCellsPadding: const EdgeInsets.symmetric(
      horizontal: 12,
      vertical: 9,
    ),
    tableHeadCellsDecoration: BoxDecoration(
      color: colors.surfaceContainerHighest,
    ),
    tableVerticalAlignment: TableCellVerticalAlignment.middle,
    horizontalRuleDecoration: BoxDecoration(
      border: Border(top: BorderSide(color: colors.outlineVariant, width: 1)),
    ),
  );
}
