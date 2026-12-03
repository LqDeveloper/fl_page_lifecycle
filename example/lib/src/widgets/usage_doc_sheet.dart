import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'demo_theme.dart';

/// 查看某个示例页的使用文档。
///
/// 文档是 `assets/docs/` 下的 Markdown 文件，与示例页一一对应：讲这个能力是做
/// 什么的、怎么接入、有哪些要注意的地方。
abstract final class UsageDocSheet {
  /// [doc] 是 `assets/docs/` 下的文件名（不带 `.md`），如 `page_view_page`。
  static Future<void> show(BuildContext context, String doc) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: false,
      // 起名后 FlPageTracker 的日志里能看出这是文档弹层。
      routeSettings: RouteSettings(name: 'doc:$doc'),
      builder: (_) =>
          FractionallySizedBox(heightFactor: 0.94, child: _DocView(doc: doc)),
    );
  }
}

class _DocView extends StatefulWidget {
  const _DocView({required this.doc});

  final String doc;

  @override
  State<_DocView> createState() => _DocViewState();
}

class _DocViewState extends State<_DocView> {
  late final Future<String> _markdown = rootBundle.loadString(
    'assets/docs/${widget.doc}.md',
  );

  @override
  Widget build(BuildContext context) {
    final c = DemoColors.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 52,
          child: Row(
            children: [
              const SizedBox(width: 84),
              Expanded(
                child: Text(
                  '使用文档',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: c.label,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.4,
                  ),
                ),
              ),
              SizedBox(
                width: 84,
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text(
                    '完成',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ),
        const Hairline(),
        Expanded(
          child: FutureBuilder<String>(
            future: _markdown,
            builder: (context, snapshot) => switch (snapshot) {
              AsyncSnapshot(hasError: true) => Center(
                child: Text(
                  '读取失败：${snapshot.error}',
                  style: TextStyle(color: c.secondaryLabel),
                ),
              ),
              AsyncSnapshot(:final data?) => SelectionArea(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
                  children: _MarkdownBuilder(context).build(data),
                ),
              ),
              _ => const Center(child: CircularProgressIndicator.adaptive()),
            },
          ),
        ),
      ],
    );
  }
}

/// 只认文档里用到的那几种写法：`#` / `##` 标题、段落、`-` 列表、
/// ```` ``` ```` 代码块，以及行内的 `代码` 和 **加粗**。
class _MarkdownBuilder {
  _MarkdownBuilder(this.context) : c = DemoColors.of(context);

  final BuildContext context;
  final DemoColors c;

  List<Widget> build(String markdown) {
    final widgets = <Widget>[];
    final lines = markdown.split('\n');
    final paragraph = <String>[];

    void flushParagraph() {
      if (paragraph.isEmpty) return;
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _inline(paragraph.join(), _body),
        ),
      );
      paragraph.clear();
    }

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.startsWith('```')) {
        flushParagraph();
        final code = <String>[];
        for (i++; i < lines.length && !lines[i].startsWith('```'); i++) {
          code.add(lines[i]);
        }
        widgets.add(_CodeBlock(code: code.join('\n')));
      } else if (line.startsWith('# ')) {
        flushParagraph();
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              line.substring(2),
              style: TextStyle(
                color: c.label,
                fontSize: 26,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.6,
              ),
            ),
          ),
        );
      } else if (line.startsWith('## ')) {
        flushParagraph();
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 8),
            child: Text(
              line.substring(3),
              style: TextStyle(
                color: c.label,
                fontSize: 19,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.4,
              ),
            ),
          ),
        );
      } else if (line.startsWith('- ')) {
        flushParagraph();
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 9, right: 10),
                  child: Container(
                    width: 5,
                    height: 5,
                    decoration: BoxDecoration(
                      color: c.secondaryLabel,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                Expanded(child: _inline(line.substring(2), _body)),
              ],
            ),
          ),
        );
      } else if (line.trim().isEmpty) {
        flushParagraph();
      } else {
        paragraph.add(line);
      }
    }
    flushParagraph();
    return widgets;
  }

  TextStyle get _body =>
      TextStyle(color: c.label, fontSize: 15, height: 1.6, letterSpacing: -0.2);

  static final _inlineToken = RegExp(r'`([^`]+)`|\*\*([^*]+)\*\*');

  /// 行内的 `代码` 用等宽字体加浅底色，**加粗** 用半粗体。
  Widget _inline(String text, TextStyle style) {
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _inlineToken.allMatches(text)) {
      if (m.start > last) {
        spans.add(TextSpan(text: text.substring(last, m.start)));
      }
      final code = m.group(1);
      if (code != null) {
        spans.add(
          TextSpan(
            text: ' $code ',
            style: TextStyle(
              fontFamily: DemoTheme.mono,
              fontFamilyFallback: DemoTheme.monoFallback,
              fontSize: 13.5,
              color: c.label,
              backgroundColor: c.segmentFill,
            ),
          ),
        );
      } else {
        spans.add(
          TextSpan(
            text: m.group(2),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        );
      }
      last = m.end;
    }
    if (last < text.length) {
      spans.add(TextSpan(text: text.substring(last)));
    }
    return Text.rich(TextSpan(children: spans), style: style);
  }
}

/// 代码块：圆角浅底，可横向滚动，Dart 语法高亮。
class _CodeBlock extends StatelessWidget {
  const _CodeBlock({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final palette = dark ? _CodePalette.dark : _CodePalette.light;
    final c = DemoColors.of(context);

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: dark ? c.cell : const Color(0xFFF6F6F8),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.separator, width: 0.5),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Text.rich(
          TextSpan(children: _highlightDart(code, palette)),
          softWrap: false,
          style: TextStyle(
            fontFamily: DemoTheme.mono,
            fontFamilyFallback: DemoTheme.monoFallback,
            fontSize: 12.5,
            height: 1.55,
            color: palette.plain,
          ),
        ),
      ),
    );
  }
}

/// Xcode 默认主题的配色。
class _CodePalette {
  const _CodePalette({
    required this.plain,
    required this.keyword,
    required this.string,
    required this.comment,
    required this.number,
    required this.type,
    required this.annotation,
    required this.lineNumber,
  });

  final Color plain;
  final Color keyword;
  final Color string;
  final Color comment;
  final Color number;
  final Color type;
  final Color annotation;
  final Color lineNumber;

  static const light = _CodePalette(
    plain: Color(0xFF1F1F24),
    keyword: Color(0xFF9B2393),
    string: Color(0xFFC41A16),
    comment: Color(0xFF5D6C79),
    number: Color(0xFF1C00CF),
    type: Color(0xFF0B4F79),
    annotation: Color(0xFF643820),
    lineNumber: Color(0xFFB4B4B8),
  );

  static const dark = _CodePalette(
    plain: Color(0xFFE6E6E8),
    keyword: Color(0xFFFC5FA3),
    string: Color(0xFFFC6A5D),
    comment: Color(0xFF7F8C98),
    number: Color(0xFFD0BF69),
    type: Color(0xFF5DD8FF),
    annotation: Color(0xFFFD8F3F),
    lineNumber: Color(0xFF5A5A5F),
  );
}

final _token = RegExp(
  r'(//[^\n]*)' // 注释
  r"|('(?:\\.|[^'\\\n])*'" // 单引号字符串
  r'|"(?:\\.|[^"\\\n])*")' // 双引号字符串
  r'|(@\w+)' // 注解
  r'|\b(\d+(?:\.\d+)?)\b' // 数字
  r'|\b(abstract|as|async|await|break|case|catch|class|const|continue|default|'
  r'else|enum|extends|false|final|for|get|if|implements|import|in|is|late|'
  r'mixin|new|null|on|part|required|return|sealed|set|static|super|switch|'
  r'this|throw|true|try|var|void|while|with|yield)\b' // 关键字
  r'|\b([A-Z]\w*)\b', // 类型
);

/// 一个够用的 Dart 语法高亮：注释、字符串、注解、数字、关键字、类型。
List<TextSpan> _highlightDart(String source, _CodePalette p) {
  final spans = <TextSpan>[];
  var last = 0;
  for (final m in _token.allMatches(source)) {
    if (m.start > last) {
      spans.add(TextSpan(text: source.substring(last, m.start)));
    }
    final color = m.group(1) != null
        ? p.comment
        : m.group(2) != null
        ? p.string
        : m.group(3) != null
        ? p.annotation
        : m.group(4) != null
        ? p.number
        : m.group(5) != null
        ? p.keyword
        : p.type;
    spans.add(
      TextSpan(
        text: m.group(0),
        style: TextStyle(
          color: color,
          fontWeight: m.group(5) != null ? FontWeight.w600 : null,
        ),
      ),
    );
    last = m.end;
  }
  if (last < source.length) {
    spans.add(TextSpan(text: source.substring(last)));
  }
  return spans;
}
