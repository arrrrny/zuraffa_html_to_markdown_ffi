// Boundary / malformed HTML fixtures (issue #1, ZHM-V8-000).
//
// Representative malformed and HTML-boundary inputs a scraper page can throw at
// the converter. The pure-Dart mock must convert them without crashing — an
// unclosed tag, an empty document, and deep nesting all produce *some* Markdown
// (possibly empty) rather than an unhandled exception. A real malformed-input
// *failure* is modeled by the corrupt-boundary MockScenarioPolicy, covered in
// conversion_port_test.dart.
import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart';

void main() {
  final port = MockMarkdownConversionPort();

  test('unclosed tags convert without crashing', () async {
    final html = File(
      'test/fixtures/malformed_unclosed.html',
    ).readAsStringSync();
    final r = await port.convert(id: 'fx1', html: html);
    expect(r.markdown, isA<String>());
    // The unclosed fixture carries an <img>; assert it converts to markdown
    // image syntax (regression guard for the _attr bug where src/alt were
    // never extracted, rendering `![]()`).
    expect(r.markdown, contains('![a picture](pic.png)'));
  });

  test('links and images convert to markdown syntax', () async {
    final r = await port.convert(
      id: 'fx-links',
      html:
          '<a href="https://example.com">click</a>'
          '<img src="pic.png" alt="a picture">',
    );
    expect(r.markdown, contains('[click](https://example.com)'));
    expect(r.markdown, contains('![a picture](pic.png)'));
  });

  test('empty / whitespace document converts to empty output', () async {
    final html = File('test/fixtures/malformed_empty.html').readAsStringSync();
    final r = await port.convert(id: 'fx2', html: html);
    expect(r.markdown.trim(), isEmpty);
  });

  test('deep nesting converts without a stack overflow', () async {
    final html = File(
      'test/fixtures/malformed_deep_nesting.html',
    ).readAsStringSync();
    final r = await port.convert(id: 'fx3', html: html);
    expect(r.markdown, contains('deep text'));
  });
}
