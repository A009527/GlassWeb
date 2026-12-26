import 'package:material_ui/material_ui.dart';

/// Lightweight regex syntax highlighter for the built-in text editor.
/// It is not a parser: it colours strings, comments, numbers and keywords.
class SyntaxHighlighter {
  static const _stringToken =
      r'''(?<str>"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*')''';
  static const _numberToken = r'(?<num>\b\d+(?:\.\d+)?\b)';
  static const _keywords =
      r'\b(?:if|else|elseif|for|foreach|while|do|switch|case|default|break|continue|'
      r'function|fn|return|class|interface|extends|implements|new|import|export|from|'
      r'include|include_once|require|require_once|echo|print|public|private|protected|'
      r'static|const|let|var|final|async|await|try|catch|finally|throw|typeof|instanceof|'
      r'true|false|null|nil|undefined|SELECT|INSERT|UPDATE|DELETE|FROM|WHERE|CREATE|'
      r'TABLE|DATABASE|VALUES|INTO|SET|ORDER|BY|LIMIT|int|string|bool|float|void|'
      r'self|this|parent|def|lambda|pass|with|as|and|or|not)\b';

  static String languageFor(String path) {
    final dot = path.lastIndexOf('.');
    if (dot < 0) return 'text';
    final ext = path.substring(dot + 1).toLowerCase();
    return switch (ext) {
      'php' => 'php',
      'js' || 'mjs' || 'jsx' || 'ts' || 'tsx' => 'js',
      'css' => 'css',
      'html' || 'htm' || 'xml' || 'svg' => 'html',
      'sql' => 'sql',
      'json' => 'json',
      'py' => 'python',
      _ => 'text',
    };
  }

  /// Compiled patterns keyed by language. The editor rebuilds the highlighted
  /// span on every keystroke, so recompiling the (large) regex each time was
  /// unnecessary work; the set of languages is fixed and small.
  static final Map<String, RegExp> _patterns = {};

  static RegExp _patternFor(String language) {
    return _patterns.putIfAbsent(language, () {
      final comment = switch (language) {
        'php' || 'python' => r'(?<comment>/\*[\s\S]*?\*/|//[^\n]*|#[^\n]*)',
        'html' || 'css' => r'(?<comment><!--[\s\S]*?-->|/\*[\s\S]*?\*/)',
        'sql' => r'(?<comment>/\*[\s\S]*?\*/|--[^\n]*)',
        _ => r'(?<comment>/\*[\s\S]*?\*/|//[^\n]*)',
      };
      return RegExp('$_stringToken|$comment|$_numberToken|(?<kw>$_keywords)');
    });
  }

  static TextSpan highlight({
    required String text,
    required TextStyle? baseStyle,
    required Brightness brightness,
    required String language,
  }) {
    final dark = brightness == Brightness.dark;
    final stringColor = dark
        ? const Color(0xFFFBBF24)
        : const Color(0xFFB45309);
    final commentColor = dark
        ? const Color(0xFF6EE7B7)
        : const Color(0xFF047857);
    final numberColor = dark
        ? const Color(0xFF67E8F9)
        : const Color(0xFF0E7490);
    final keywordColor = dark
        ? const Color(0xFFC4B5FD)
        : const Color(0xFF5B21B6);

    final pattern = _patternFor(language);
    final spans = <TextSpan>[];
    var index = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > index) {
        spans.add(
          TextSpan(text: text.substring(index, match.start), style: baseStyle),
        );
      }
      Color? color;
      FontWeight? weight;
      if (match.namedGroup('str') != null) {
        color = stringColor;
      } else if (match.namedGroup('comment') != null) {
        color = commentColor;
      } else if (match.namedGroup('num') != null) {
        color = numberColor;
      } else if (match.namedGroup('kw') != null) {
        color = keywordColor;
        weight = FontWeight.w600;
      }
      spans.add(
        TextSpan(
          text: match.group(0),
          style: color == null
              ? baseStyle
              : baseStyle?.copyWith(color: color, fontWeight: weight),
        ),
      );
      index = match.end;
    }
    if (index < text.length) {
      spans.add(TextSpan(text: text.substring(index), style: baseStyle));
    }
    return TextSpan(style: baseStyle, children: spans);
  }
}

/// [TextEditingController] that renders syntax-highlighted text spans.
class HighlightingTextEditingController extends TextEditingController {
  HighlightingTextEditingController({super.text, required this.language});

  String language;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (text.isEmpty) return TextSpan(style: style, text: '');
    return SyntaxHighlighter.highlight(
      text: text,
      baseStyle: style,
      brightness: Theme.of(context).brightness,
      language: language,
    );
  }
}
