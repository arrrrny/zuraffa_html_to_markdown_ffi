/// A markdown conversion port for a host with no usable backend (issue #1,
/// ZHM-V8-000; v8 migration issue #4).
///
/// [isSupported] answers `false` and every conversion surfaces a typed
/// native-unavailable [AppFailure] — a scraper consumer on a host without the
/// native binary gets a structured, recoverable failure instead of a
/// `dart:ffi` crash at call time.
library;

import 'package:zuraffa_core/zuraffa_core.dart';

import 'markdown_conversion_port.dart';
import 'markdown_conversion_result.dart';
import 'markdown_failures.dart';

/// A port whose native backend is unavailable.
class UnavailableMarkdownConversionPort extends MarkdownConversionPort {
  /// Creates an unavailable port.
  const UnavailableMarkdownConversionPort();

  @override
  Future<Result<bool, AppFailure>> isSupported(ZfaContext context) async =>
      const Ok<bool, AppFailure>(false);

  @override
  Future<Result<MarkdownConversionResult, AppFailure>> convert({
    required String id,
    required String html,
    int? maxInputBytes,
    required ZfaContext context,
  }) async {
    // The context's typed abort wins over the unavailable-backend failure: a
    // cancelled or expired call must surface CancelledFailure/TimeoutFailure,
    // not a misleading native-unavailable error.
    final abort = context.abortFailure;
    if (abort != null) return Err(abort);
    return Err(
      markdownNativeUnavailableFailure(
        message: 'No native markdown backend is available on this host.',
        id: id,
      ),
    );
  }
}
