/// The result of a markdown conversion (issue #1, ZHM-V8-000).
library;

/// A successful markdown conversion result.
class MarkdownConversionResult {
  /// The produced Markdown.
  final String markdown;

  /// Extracted page metadata, when the backend produced any.
  final Map<String, Object?>? metadata;

  /// The id of the conversion call that produced this result.
  final String? id;

  /// Creates a successful result.
  const MarkdownConversionResult({
    required this.markdown,
    this.metadata,
    this.id,
  });
}
