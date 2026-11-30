/// The structured failure surfaced by every [MarkdownConversionPort] (issue #1,
/// ZHM-V8-000).
///
/// A conversion never throws a bare exception: it throws a
/// [MarkdownConversionFailure] carrying a [MarkdownFailureKind], a
/// human-readable [message], and the [id] of the call that failed. The kind is
/// the machine-readable discriminator a caller branches on; [recoverable]
/// tells a retry loop whether re-running the same call unchanged can succeed.
library;

/// The machine-readable class of a [MarkdownConversionFailure].
enum MarkdownFailureKind {
  /// The conversion was aborted through its [CancelToken].
  cancelled,

  /// The input exceeded the configured size limit before conversion began.
  inputTooLarge,

  /// The HTML could not be parsed or converted (malformed / boundary input).
  conversion,

  /// No native binary is available on this host, or it failed to load.
  nativeUnavailable,
}

/// A typed conversion failure.
class MarkdownConversionFailure implements Exception {
  /// The kind of failure — the discriminator a caller branches on.
  final MarkdownFailureKind kind;

  /// A human-readable description.
  final String message;

  /// The id of the conversion call that failed, when known.
  final String? id;

  /// Whether re-running the same call unchanged may succeed.
  final bool recoverable;

  /// The optional cancellation reason, for [MarkdownFailureKind.cancelled].
  final String? cancelReason;

  /// The offending input size in bytes, for [MarkdownFailureKind.inputTooLarge].
  final int? inputBytes;

  /// The configured limit in bytes, for [MarkdownFailureKind.inputTooLarge].
  final int? limitBytes;

  /// Creates a failure with an explicit [kind].
  const MarkdownConversionFailure(
    this.kind,
    this.message, {
    this.id,
    this.recoverable = false,
    this.cancelReason,
    this.inputBytes,
    this.limitBytes,
  });

  /// A [MarkdownFailureKind.cancelled] failure.
  const MarkdownConversionFailure.cancelled({
    required this.message,
    this.id,
    this.cancelReason,
  }) : kind = MarkdownFailureKind.cancelled,
       recoverable = true,
       inputBytes = null,
       limitBytes = null;

  /// A [MarkdownFailureKind.inputTooLarge] failure.
  const MarkdownConversionFailure.inputTooLarge({
    required this.message,
    this.id,
    required this.inputBytes,
    required this.limitBytes,
  }) : kind = MarkdownFailureKind.inputTooLarge,
       recoverable = false,
       cancelReason = null;

  /// A [MarkdownFailureKind.conversion] failure.
  const MarkdownConversionFailure.conversion({
    required this.message,
    this.id,
    this.recoverable = false,
  }) : kind = MarkdownFailureKind.conversion,
       cancelReason = null,
       inputBytes = null,
       limitBytes = null;

  /// A [MarkdownFailureKind.nativeUnavailable] failure.
  const MarkdownConversionFailure.nativeUnavailable({
    required this.message,
    this.id,
    this.recoverable = true,
  }) : kind = MarkdownFailureKind.nativeUnavailable,
       cancelReason = null,
       inputBytes = null,
       limitBytes = null;

  @override
  String toString() =>
      'MarkdownConversionFailure($kind, recoverable: $recoverable): $message';
}
