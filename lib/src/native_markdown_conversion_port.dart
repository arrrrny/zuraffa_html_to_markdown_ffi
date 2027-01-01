/// The `dart:ffi`-backed markdown conversion port (issue #6).
///
/// [NativeMarkdownConversionPort] is the production adapter behind
/// [MarkdownConversionPort]: it loads the platform engine lazily through
/// [NativeLifecycle], runs each conversion through a [ZfaComputePool] so the
/// work can leave the main isolate, and maps every outcome onto the v8 failure
/// taxonomy. [NativeFfiBackend] is the [NativeBackend] that opens the engine.
library;

import 'dart:ffi';
import 'dart:io';

import 'package:zuraffa_core/zuraffa_core.dart';

import 'markdown_conversion_port.dart';
import 'markdown_conversion_request.dart';
import 'markdown_conversion_result.dart';
import 'markdown_failures.dart';
import 'native_ffi_library.dart';
import 'native_lifecycle.dart';

/// The message a conversion sends across the compute-pool boundary.
///
/// A record of plain Dart values, so an isolate-backed pool can send it: the
/// loaded library handle itself never crosses an isolate (a [DynamicLibrary]
/// is isolate-local), only the path it is opened from.
typedef NativeConversionInput = ({String? libraryPath, String html});

/// The message a conversion brings back from the compute-pool boundary.
typedef NativeConversionOutput = ({
  String markdown,
  Map<String, Object?>? metadata,
});

/// One engine handle per isolate: a [DynamicLibrary] cannot cross isolates, so
/// each isolate that runs conversions opens and keeps its own.
final Map<String, NativeFfiLibrary> _isolateLibraries = {};

NativeFfiLibrary _libraryFor(String? libraryPath) =>
    _isolateLibraries.putIfAbsent(
      libraryPath ?? '',
      () => NativeFfiLibrary.open(path: libraryPath),
    );

/// The compute-pool entry point: top-level so it is sendable to a background
/// isolate, where it opens that isolate's own engine handle.
NativeConversionOutput _convertNativeHtml(NativeConversionInput input) =>
    _libraryFor(input.libraryPath).convert(input.html);

/// The real `dart:ffi` [NativeBackend]: opens the platform engine.
class NativeFfiBackend implements NativeBackend {
  /// Creates a backend over [libraryPath], or the platform default when null.
  NativeFfiBackend({this.libraryPath});

  /// The engine binary to open, or null to resolve the platform default.
  final String? libraryPath;

  /// Opens the engine asynchronously: an explicit path is probed with an
  /// asynchronous file check, so even the load's file I/O never blocks the
  /// calling isolate.
  @override
  Future<void> load() async {
    final rawPath = libraryPath;
    final path = (rawPath != null && rawPath.isNotEmpty) ? rawPath : null;
    if (path != null && !await File(path).exists()) {
      throw StateError('No native markdown engine at $path.');
    }
    _libraryFor(path);
  }
}

/// A [MarkdownConversionPort] over the real `dart:ffi` engine.
///
/// The conversion itself runs through the injected [ZfaComputePool] (an
/// isolate-backed pool in production, [InlineComputePool] by default), so this
/// port never pins the caller's isolate to a native call.
class NativeMarkdownConversionPort extends MarkdownConversionPort {
  /// Creates the port.
  ///
  /// [computePool] moves the conversion off the calling isolate;
  /// [lifecycle] overrides the lazy native lifecycle (tests inject a fake
  /// backend); [libraryPath] selects the engine binary; [maxInputBytes] is
  /// the per-port input limit applied when a request carries none.
  NativeMarkdownConversionPort({
    this._computePool = const InlineComputePool(),
    NativeLifecycle? lifecycle,
    this.libraryPath,
    this.maxInputBytes = MarkdownConversionRequest.defaultMaxInputBytes,
  }) : _lifecycle =
           lifecycle ??
           NativeLifecycle(NativeFfiBackend(libraryPath: libraryPath)) {
    RangeError.checkNotNegative(maxInputBytes, 'maxInputBytes');
  }

  final ZfaComputePool _computePool;
  final NativeLifecycle _lifecycle;

  /// The engine binary to open, or null to resolve the platform default.
  final String? libraryPath;

  /// The per-port input limit applied when a request carries none.
  final int maxInputBytes;

  @override
  Future<Result<bool, AppFailure>> isSupported(ZfaContext context) async {
    final initialized = await _lifecycle.initialize();
    return Ok<bool, AppFailure>(initialized.isOk);
  }

  @override
  Future<Result<MarkdownConversionResult, AppFailure>> convert({
    required String id,
    required String html,
    int? maxInputBytes,
    required ZfaContext context,
  }) async {
    final abort = context.abortFailure;
    if (abort != null) return Err(abort);

    final request = MarkdownConversionRequest(
      html: html,
      maxInputBytes: maxInputBytes,
    );
    final effectiveLimit = request.maxInputBytes ?? this.maxInputBytes;
    if (effectiveLimit < 0) {
      return Err(
        markdownInvalidMaxInputBytesFailure(id: id, limitBytes: effectiveLimit),
      );
    }
    final bytes = request.byteLength;
    if (bytes > effectiveLimit) {
      return Err(
        markdownInputTooLargeFailure(
          id: id,
          inputBytes: bytes,
          limitBytes: effectiveLimit,
        ),
      );
    }

    if (html.contains('\x00')) {
      return Err(
        AppFailure.boundaryViolation(
          message:
              'HTML input must not contain embedded NUL bytes (call "$id").',
          code: 'markdown_invalid_input',
          violations: const [
            FieldViolation(
              path: '/html',
              expected: 'UTF-8 string without U+0000',
              actual: 'contains U+0000',
            ),
          ],
        ),
      );
    }

    final initialized = await _lifecycle.initialize();
    if (initialized case Err(:final failure)) {
      return Err(
        markdownNativeUnavailableFailure(message: failure.message, id: id),
      );
    }

    final converted = await _computePool
        .run<NativeConversionInput, NativeConversionOutput>(
          (libraryPath: libraryPath, html: html),
          _convertNativeHtml,
          context: context,
        );
    return converted.fold(
      (output) => Ok<MarkdownConversionResult, AppFailure>(
        MarkdownConversionResult(
          markdown: output.markdown,
          metadata: output.metadata,
          id: id,
        ),
      ),
      (failure) => Err(_conversionFailure(failure, id)),
    );
  }

  /// Keeps a context abort typed and wraps any other pool failure as the
  /// conversion failure it is.
  static AppFailure _conversionFailure(AppFailure failure, String id) {
    if (failure is CancelledFailure ||
        failure is TimeoutFailure ||
        failure is PolicyDeniedFailure) {
      return failure;
    }
    return markdownConversionFailure(id: id, detail: failure.message);
  }
}
