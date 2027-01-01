/// The `dart:ffi` edge of the native HTML-to-Markdown engine (issue #6).
///
/// This library owns everything that touches `dart:ffi`: resolving and opening
/// the platform binary, binding the engine's C entry points, and freeing every
/// native allocation exactly once. The conversion flow above it
/// ([NativeMarkdownConversionPort]) never sees a pointer.
///
/// Memory safety is two-layered: every handle is freed deterministically at
/// the end of the conversion that owns it, and a [NativeFinalizer] attached to
/// the owning Dart object is the backstop when an isolate dies before a handle
/// is released (a leaked Rust allocation is never reclaimed any other way).
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// The engine's opaque conversion-options handle.
final class HtmConversionOptions extends Opaque {}

/// The engine's opaque conversion-result handle.
final class HtmConversionResult extends Opaque {}

/// The platform engine's file name.
String nativeMarkdownLibraryFileName() {
  if (Platform.isMacOS || Platform.isIOS) {
    return 'libhtml_to_markdown_ffi.dylib';
  }
  if (Platform.isWindows) return 'html_to_markdown_ffi.dll';
  return 'libhtml_to_markdown_ffi.so';
}

/// The bound native engine: one open library plus its resolved entry points.
final class NativeFfiLibrary {
  NativeFfiLibrary._(this._library) {
    _htmConvert = _library
        .lookup<
          NativeFunction<
            Pointer<HtmConversionResult> Function(
              Pointer<Utf8>,
              Pointer<HtmConversionOptions>,
            )
          >
        >('htm_convert')
        .asFunction();
    _htmConversionOptionsFromJson = _library
        .lookup<
          NativeFunction<Pointer<HtmConversionOptions> Function(Pointer<Utf8>)>
        >('htm_conversion_options_from_json')
        .asFunction();
    _htmConversionOptionsFree = _library
        .lookup<NativeFunction<Void Function(Pointer<HtmConversionOptions>)>>(
          'htm_conversion_options_free',
        )
        .asFunction();
    _htmConversionResultToJson = _library
        .lookup<
          NativeFunction<Pointer<Utf8> Function(Pointer<HtmConversionResult>)>
        >('htm_conversion_result_to_json')
        .asFunction();
    _htmConversionResultFree = _library
        .lookup<NativeFunction<Void Function(Pointer<HtmConversionResult>)>>(
          'htm_conversion_result_free',
        )
        .asFunction();
    _htmFreeString = _library
        .lookup<NativeFunction<Void Function(Pointer<Utf8>)>>('htm_free_string')
        .asFunction();
    _htmLastErrorCode = _library
        .lookup<NativeFunction<Int32 Function()>>('htm_last_error_code')
        .asFunction();
    _htmLastErrorContext = _library
        .lookup<NativeFunction<Pointer<Utf8> Function()>>(
          'htm_last_error_context',
        )
        .asFunction();
    _optionsFinalizer = NativeFinalizer(
      _library.lookup<NativeFunction<Void Function(Pointer<Void>)>>(
        'htm_conversion_options_free',
      ),
    );
    _resultFinalizer = NativeFinalizer(
      _library.lookup<NativeFunction<Void Function(Pointer<Void>)>>(
        'htm_conversion_result_free',
      ),
    );
  }

  /// Opens the engine: [path] when given, then the environment overrides, the
  /// platform cache the legacy package populated, a process that already
  /// carries the engine, and finally the system loader.
  factory NativeFfiLibrary.open({String? path}) =>
      NativeFfiLibrary._(_openLibrary(path));

  final DynamicLibrary _library;

  late final Pointer<HtmConversionResult> Function(
    Pointer<Utf8>,
    Pointer<HtmConversionOptions>,
  )
  _htmConvert;
  late final Pointer<HtmConversionOptions> Function(Pointer<Utf8>)
  _htmConversionOptionsFromJson;
  late final void Function(Pointer<HtmConversionOptions>)
  _htmConversionOptionsFree;
  late final Pointer<Utf8> Function(Pointer<HtmConversionResult>)
  _htmConversionResultToJson;
  late final void Function(Pointer<HtmConversionResult>)
  _htmConversionResultFree;
  late final void Function(Pointer<Utf8>) _htmFreeString;
  late final int Function() _htmLastErrorCode;
  late final Pointer<Utf8> Function() _htmLastErrorContext;
  late final NativeFinalizer _optionsFinalizer;
  late final NativeFinalizer _resultFinalizer;

  /// Converts [html] with the engine's default options.
  ///
  /// Every native handle is released before this returns (or throws), and the
  /// finalizers stay attached as the crash backstop.
  ///
  /// Throws [ArgumentError] when [html] contains an embedded NUL (U+0000)
  /// byte: the engine's entry points take a null-terminated C string, so such
  /// input would be silently truncated at the first NUL.
  ({String markdown, Map<String, Object?>? metadata}) convert(String html) {
    if (html.contains('\x00')) {
      throw ArgumentError.value(
        html,
        'html',
        'HTML input must not contain embedded NUL (U+0000) bytes.',
      );
    }
    Pointer<Utf8>? htmlPointer;
    Pointer<Utf8>? optionsJsonPointer;
    _OwnedNative<HtmConversionOptions>? options;
    _OwnedNative<HtmConversionResult>? result;
    try {
      htmlPointer = html.toNativeUtf8();
      optionsJsonPointer = '{}'.toNativeUtf8();
      final optionsHandle = _htmConversionOptionsFromJson(optionsJsonPointer);
      if (optionsHandle == nullptr) {
        throw StateError(_lastError('creating conversion options'));
      }
      options = _OwnedNative(
        optionsHandle,
        _optionsFinalizer,
        _htmConversionOptionsFree,
      );
      final resultHandle = _htmConvert(htmlPointer, optionsHandle);
      if (resultHandle == nullptr) {
        throw StateError(_lastError('converting the HTML'));
      }
      result = _OwnedNative(
        resultHandle,
        _resultFinalizer,
        _htmConversionResultFree,
      );
      final jsonPointer = _htmConversionResultToJson(resultHandle);
      if (jsonPointer == nullptr) {
        throw StateError(_lastError('serializing the conversion result'));
      }
      try {
        return _decodeResult(jsonPointer.toDartString());
      } finally {
        _htmFreeString(jsonPointer);
      }
    } finally {
      result?.release();
      options?.release();
      if (optionsJsonPointer != null) malloc.free(optionsJsonPointer);
      if (htmlPointer != null) malloc.free(htmlPointer);
    }
  }

  /// The engine's last error, as a human-readable message.
  String _lastError(String whileDoing) {
    final code = _htmLastErrorCode();
    final contextPointer = _htmLastErrorContext();
    final context = contextPointer == nullptr
        ? null
        : contextPointer.toDartString();
    return 'The native markdown engine failed while $whileDoing '
        '(error code $code${context == null ? '' : ': $context'}).';
  }

  static ({String markdown, Map<String, Object?>? metadata}) _decodeResult(
    String json,
  ) {
    final decoded = jsonDecode(json);
    if (decoded is! Map) {
      throw FormatException(
        'The native markdown engine answered a non-object result: $json',
      );
    }
    final content = decoded['content'];
    final metadata = decoded['metadata'];
    return (
      markdown: content is String ? content : '',
      metadata: metadata is Map ? Map<String, Object?>.from(metadata) : null,
    );
  }

  static DynamicLibrary _openLibrary(String? path) {
    if (path != null && path.isNotEmpty) return DynamicLibrary.open(path);
    for (final name in const [
      'ZURAFFA_HTML_TO_MARKDOWN_FFI_LIB_PATH',
      'HTML_TO_MARKDOWN_FFI_LIB_PATH',
    ]) {
      final value = Platform.environment[name];
      if (value != null && value.isNotEmpty) return DynamicLibrary.open(value);
    }
    final home = Platform.environment['HOME'];
    final cached = home == null
        ? null
        : '$home/.html_to_markdown_ffi/${nativeMarkdownLibraryFileName()}';
    if (cached != null && File(cached).existsSync()) {
      try {
        return DynamicLibrary.open(cached);
      } on ArgumentError {
        // Fall through to the next resolution step.
      }
    }
    final process = DynamicLibrary.process();
    if (_exportsEngine(process)) return process;
    return DynamicLibrary.open(nativeMarkdownLibraryFileName());
  }

  /// Whether [library] actually exports the engine's entry point: opening
  /// `process`/`executable` always succeeds, so only a resolved symbol proves
  /// the engine is there.
  static bool _exportsEngine(DynamicLibrary library) {
    try {
      library.lookup<NativeFunction<Void Function()>>('htm_convert');
      return true;
    } on ArgumentError {
      return false;
    }
  }
}

/// A native handle owned by a Dart object.
///
/// [release] frees it exactly once; if the object dies first, the attached
/// [NativeFinalizer] frees it instead.
final class _OwnedNative<T extends NativeType> implements Finalizable {
  _OwnedNative(this.pointer, this._finalizer, this._free) {
    _finalizer.attach(this, pointer.cast(), detach: this);
  }

  final Pointer<T> pointer;
  final NativeFinalizer _finalizer;
  final void Function(Pointer<T>) _free;
  bool _released = false;

  void release() {
    if (_released) return;
    _released = true;
    _finalizer.detach(this);
    _free(pointer);
  }
}
