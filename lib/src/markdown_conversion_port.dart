/// The typed, platform-neutral markdown conversion port (issue #1,
/// ZHM-V8-000; v8 migration issue #4).
///
/// Every adapter and the pure-Dart mock implement this contract. It carries no
/// `dart:ffi` detail: a parser or application domain depends on this port, and
/// the native-binary seam lives behind it ([NativeLifecycle] and the platform
/// adapters). A conversion is bounded by the request's size limit and by the
/// [ZfaContext]'s cancellation / deadline, and surfaces every failure as a
/// typed [AppFailure] inside a [Result] — never a thrown bare exception.
library;

import 'package:zuraffa_core/zuraffa_core.dart';

import 'markdown_conversion_result.dart';

/// The markdown conversion contract.
abstract class MarkdownConversionPort {
  /// Creates a port.
  const MarkdownConversionPort();

  /// Whether this host can run a conversion at all (a native binary is
  /// loadable, or the backend is a pure-Dart mock).
  ///
  /// An unsupported host answers [Ok] with `false`; a probe that genuinely
  /// fails answers [Err] with the typed failure.
  Future<Result<bool, AppFailure>> isSupported(ZfaContext context);

  /// Converts [html] to Markdown.
  ///
  /// [id] identifies the call in failure messages and results. [context]
  /// carries cooperative cancellation, the deadline and the cost budget:
  /// a cancelled or expired context aborts the conversion with the typed
  /// [AppFailure] the context selected ([CancelledFailure], [TimeoutFailure],
  /// [PolicyDeniedFailure]). Input beyond [maxInputBytes] is rejected with a
  /// [BoundaryViolationFailure] before conversion begins. A `null`
  /// [maxInputBytes] (the default) lets the port apply its own configured
  /// limit; a non-null value is honored verbatim.
  ///
  /// Never throws for a conversion failure: every failure is returned as an
  /// [Err] carrying an [AppFailure].
  Future<Result<MarkdownConversionResult, AppFailure>> convert({
    required String id,
    required String html,
    int? maxInputBytes,
    required ZfaContext context,
  });
}
