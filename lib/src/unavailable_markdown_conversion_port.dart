/// A markdown conversion port for a host with no usable backend (issue #1,
/// ZHM-V8-000).
///
/// [isSupported] is `false` and every conversion surfaces a typed
/// [MarkdownFailureKind.nativeUnavailable] failure — a scraper consumer on a
/// host without the native binary gets a structured, recoverable failure
/// instead of a `dart:ffi` crash at call time.
library;

import 'package:zuraffa/zuraffa.dart';

import 'markdown_conversion_failure.dart';
import 'markdown_conversion_port.dart';
import 'markdown_conversion_request.dart';
import 'markdown_conversion_result.dart';

/// A port whose native backend is unavailable.
class UnavailableMarkdownConversionPort extends MarkdownConversionPort {
  /// Creates an unavailable port.
  const UnavailableMarkdownConversionPort();

  @override
  Future<bool> isSupported() async => false;

  @override
  Future<MarkdownConversionResult> convert({
    required String id,
    required String html,
    int maxInputBytes = MarkdownConversionRequest.defaultMaxInputBytes,
    CancelToken? cancelToken,
  }) async {
    throw MarkdownConversionFailure.nativeUnavailable(
      message: 'No native markdown backend is available on this host.',
      id: id,
    );
  }
}
