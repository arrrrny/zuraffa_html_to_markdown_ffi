/// The typed, platform-neutral markdown conversion port (issue #1,
/// ZHM-V8-000).
///
/// Every adapter and the pure-Dart mock implement this contract. It carries no
/// `dart:ffi` detail: a parser or application domain depends on this port, and
/// the native-binary seam lives behind it ([NativeLifecycle] and the platform
/// adapters). A conversion is cancellable through a [CancelToken], bounded by
/// the request's size limit, and surfaces every failure as a typed
/// [MarkdownConversionFailure].
library;

import 'package:zuraffa/zuraffa.dart';

import 'markdown_conversion_failure.dart';
import 'markdown_conversion_result.dart';

/// The markdown conversion contract.
abstract class MarkdownConversionPort {
  /// Creates a port.
  const MarkdownConversionPort();

  /// Whether this host can run a conversion at all (a native binary is
  /// loadable, or the backend is a pure-Dart mock).
  Future<bool> isSupported();

  /// Converts [html] to Markdown.
  ///
  /// [id] identifies the call in failure messages and results. [cancelToken],
  /// when cancelled, aborts the conversion with a
  /// [MarkdownFailureKind.cancelled] failure. Input beyond [maxInputBytes] is
  /// rejected with [MarkdownFailureKind.inputTooLarge] before conversion begins.
  /// A `null` [maxInputBytes] (the default) lets the port apply its own
  /// configured limit; a non-null value is honored verbatim.
  ///
  /// Throws a [MarkdownConversionFailure] on any failure — never a bare
  /// exception.
  Future<MarkdownConversionResult> convert({
    required String id,
    required String html,
    int? maxInputBytes,
    CancelToken? cancelToken,
  });
}
