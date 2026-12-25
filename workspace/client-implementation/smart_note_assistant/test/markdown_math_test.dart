import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:smart_note_assistant/markdown_math.dart';

void main() {
  testWidgets('renders inline and display TeX delimiters', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Markdown(
            data: r'''
Inline $x^2$ and \(\frac{a}{b}\).

$$
\sum_{i=1}^{n} i
$$

\[ \int_0^1 x\,dx \]

| Formula |
| --- |
| $a \in A$ |
''',
            blockSyntaxes: markdownMathBlockSyntaxes,
            inlineSyntaxes: markdownMathInlineSyntaxes,
            builders: markdownMathBuilders,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final mathWidgets = tester.widgetList<Math>(find.byType(Math)).toList();
    expect(mathWidgets, hasLength(5));
    expect(
      mathWidgets.where((math) => math.mathStyle == MathStyle.text),
      hasLength(3),
    );
    expect(
      mathWidgets.where((math) => math.mathStyle == MathStyle.display),
      hasLength(2),
    );
  });

  testWidgets('does not parse math delimiters inside code blocks', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Markdown(
            data: r'''
Inline $y$; literal code: `$x^2$`.

```tex
\(\frac{a}{b}\)
```
''',
            blockSyntaxes: markdownMathBlockSyntaxes,
            inlineSyntaxes: markdownMathInlineSyntaxes,
            builders: markdownMathBuilders,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(Math), findsOneWidget);
  });
}
