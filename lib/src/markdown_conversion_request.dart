/// The input to a markdown conversion (issue #1, ZHM-V8-000).
///
/// Carries the raw [html] and the [maxInputBytes] size limit the port enforces
/// before any conversion begins. The limit is per-request so a scraper can
/// tighten it for a known-bounded page and loosen it for a large document
/// without reconfiguring the port.
library;

/// A markdown conversion request.
class MarkdownConversionRequest {
  /// The HTML to convert.
  final String html;

  /// The maximum accepted input size in bytes. Input larger than this is
  /// rejected with a boundary-violation failure (`markdown_input_too_large`)
  /// before conversion.
  ///
  /// `null` means "unspecified": the port falls back to its own configured
  /// limit. A non-null value is honored verbatim — including one equal to
  /// [defaultMaxInputBytes] — so a caller can loosen a tightly-constructed
  /// port without the value being mistaken for "omitted".
  final int? maxInputBytes;

  /// Creates a request with a size limit.
  const MarkdownConversionRequest({required this.html, this.maxInputBytes});

  /// The default per-request input limit (10 MiB).
  static const int defaultMaxInputBytes = 10 * 1024 * 1024;

  /// The UTF-8 byte length of [html].
  int get byteLength {
    var bytes = 0;
    for (var i = 0; i < html.length; i++) {
      final unit = html.codeUnitAt(i);
      if (unit <= 0x7F) {
        bytes += 1;
      } else if (unit <= 0x7FF) {
        bytes += 2;
      } else if (unit >= 0xD800 && unit <= 0xDBFF) {
        if (i + 1 < html.length) {
          final next = html.codeUnitAt(i + 1);
          if (next >= 0xDC00 && next <= 0xDFFF) {
            bytes += 4;
            i++;
            continue;
          }
        }
        bytes += 3; // lone high surrogate -> U+FFFD replacement
      } else {
        bytes += 3; // BMP or lone low surrogate -> U+FFFD replacement
      }
    }
    return bytes;
  }
}
