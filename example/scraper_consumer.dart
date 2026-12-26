// Scraper consumer example (issue #1, ZHM-V8-000; v8 migration #4).
//
// Shows a scraper replacing the legacy
// `package:html_to_markdown_ffi/html_to_markdown.dart` import with the v8
// [MarkdownConversionPort] WITHOUT changing parser behavior: the same HTML in,
// the same Markdown out. The legacy top-level `convert(html)` becomes
// `port.convert(id:, html:, context:)`; cancellation, deadlines and size
// limits ride on the [ZfaContext] and are opt-in.
//
// Run: dart run example/scraper_consumer.dart
import 'package:zuraffa_core/zuraffa_core.dart';
import 'package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart';

Future<void> main() async {
  // Legacy: `convert(html)` from html_to_markdown_ffi.
  // v8: a port. The pure-Dart mock needs no native binary, so this runs
  // anywhere; a production scraper wires a native-backed port instead.
  final MarkdownConversionPort port = MockMarkdownConversionPort();

  final html =
      '<h1>Product</h1><p>Price: <b>\$9.99</b></p>'
      '<ul><li>Fast</li><li>Cheap</li></ul>';

  // The context carries cancellation, the deadline and the cost budget; a
  // scraper can bound a page and abort a slow one through it.
  final context = ZfaContext.root();

  final result = await port.convert(
    id: 'scrape-1',
    html: html,
    maxInputBytes: 1024 * 1024,
    context: context,
  );

  final markdown = result.fold(
    (converted) => converted.markdown,
    (failure) => 'conversion failed: ${failure.message}',
  );

  // ignore: avoid_print — demo prints the conversion result to stdout
  print(markdown);
}
