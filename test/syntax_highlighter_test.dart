import 'package:flutter_test/flutter_test.dart';
import 'package:glassweb/features/files/presentation/syntax_highlighter.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('detects languages from file extensions', () {
    expect(SyntaxHighlighter.languageFor('index.php'), 'php');
    expect(SyntaxHighlighter.languageFor('app.min.js'), 'js');
    expect(SyntaxHighlighter.languageFor('style.CSS'), 'css');
    expect(SyntaxHighlighter.languageFor('page.html'), 'html');
    expect(SyntaxHighlighter.languageFor('dump.sql'), 'sql');
    expect(SyntaxHighlighter.languageFor('data.json'), 'json');
    expect(SyntaxHighlighter.languageFor('script.py'), 'python');
    expect(SyntaxHighlighter.languageFor('README'), 'text');
  });

  test('highlight keeps the original text and produces spans', () {
    const source = '<?php echo "hi"; // comment\n\$x = 42;';
    final span = SyntaxHighlighter.highlight(
      text: source,
      baseStyle: const TextStyle(),
      brightness: Brightness.dark,
      language: 'php',
    );
    expect(span.toPlainText(), source);
    expect(span.children, isNotEmpty);
    for (final child in span.children!.cast<TextSpan>()) {
      expect(child.style, isNotNull);
    }
  });

  test('highlight produces the same result on repeated calls (cached pattern)', () {
    const source = 'if (a) { return 1; }';
    TextSpan call() => SyntaxHighlighter.highlight(
      text: source,
      baseStyle: const TextStyle(),
      brightness: Brightness.dark,
      language: 'js',
    );
    final first = call();
    final second = call();
    expect(second.toPlainText(), first.toPlainText());
    expect(second.children!.length, first.children!.length);
  });
}
