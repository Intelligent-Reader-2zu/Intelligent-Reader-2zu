import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

const List<md.BlockSyntax> markdownMathBlockSyntaxes = <md.BlockSyntax>[
  DisplayMathSyntax(),
];

final List<md.InlineSyntax> markdownMathInlineSyntaxes = <md.InlineSyntax>[
  InlineMathSyntax(),
];

final Map<String, MarkdownElementBuilder> markdownMathBuilders =
    <String, MarkdownElementBuilder>{
      'mathDisplay': MathElementBuilder(display: true),
      'mathInline': MathElementBuilder(display: false),
    };

class InlineMathSyntax extends md.InlineSyntax {
  InlineMathSyntax()
    : super(r'(?<!\\)\$(?!\$)([^$\r\n]+?)\$(?!\$)|\\\((.+?)\\\)');

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final expression = match[1] ?? match[2];
    if (expression == null || expression.trim().isEmpty) {
      return false;
    }

    parser.addNode(md.Element.text('mathInline', expression.trim()));
    return true;
  }
}

class DisplayMathSyntax extends md.BlockSyntax {
  const DisplayMathSyntax();

  @override
  RegExp get pattern => RegExp(r'^\s*(?:\$\$|\\\[)');

  @override
  bool canParse(md.BlockParser parser) {
    final line = parser.current.content.trim();
    return line == r'$$' ||
        line == r'\[' ||
        (line.startsWith(r'$$') && line.endsWith(r'$$')) ||
        (line.startsWith(r'\[') && line.endsWith(r'\]'));
  }

  @override
  md.Node parse(md.BlockParser parser) {
    final line = parser.current.content.trim();
    final opener = line.startsWith(r'\[') ? r'\[' : r'$$';
    final closer = opener == r'\[' ? r'\]' : r'$$';
    final firstLine = line.substring(opener.length);
    final inlineClose = firstLine.indexOf(closer);

    if (inlineClose >= 0) {
      parser.advance();
      return md.Element.text(
        'mathDisplay',
        firstLine.substring(0, inlineClose).trim(),
      );
    }

    final content = StringBuffer();
    if (firstLine.isNotEmpty) {
      content.writeln(firstLine);
    }
    parser.advance();

    while (!parser.isDone && parser.current.content.trim() != closer) {
      content.writeln(parser.current.content);
      parser.advance();
    }
    if (!parser.isDone) {
      parser.advance();
    }

    return md.Element.text('mathDisplay', content.toString().trim());
  }
}

class MathElementBuilder extends MarkdownElementBuilder {
  MathElementBuilder({required this.display});

  final bool display;

  @override
  bool isBlockElement() => display;

  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final expression = element.textContent;
    final style =
        preferredStyle ??
        parentStyle ??
        Theme.of(context).textTheme.bodyLarge ??
        const TextStyle(fontSize: 16);
    final math = Math.tex(
      expression,
      mathStyle: display ? MathStyle.display : MathStyle.text,
      textStyle: style,
      onErrorFallback: (_) => Text(expression, style: style),
    );

    if (!display) {
      return math;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: math,
      ),
    );
  }
}
