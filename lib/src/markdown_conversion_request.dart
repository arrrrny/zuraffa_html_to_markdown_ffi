/// The input to a markdown conversion (issue #1, ZHM-V8-000).
///
/// Carries the raw [html] and the [maxInputBytes] size limit the port enforces
/// before any conversion begins. The limit is per-request so a scraper can
/// tighten it for a known-bounded page and loosen it for a large document
/// without reconfiguring the port.
library;

import 'dart:convert';

/// A markdown conversion request.
class MarkdownConversionRequest {
  /// The HTML to convert.
  final String html;

  /// The maximum accepted input size in bytes. Input larger than this is
  /// rejected with [MarkdownFailureKind.inputTooLarge] before conversion.
  final int maxInputBytes;

  /// Creates a request with a size limit.
  const MarkdownConversionRequest({
    required this.html,
    this.maxInputBytes = defaultMaxInputBytes,
  });

  /// The default per-request input limit (10 MiB).
  static const int defaultMaxInputBytes = 10 * 1024 * 1024;

  /// The UTF-8 byte length of [html].
  int get byteLength => utf8.encode(html).length;
}
