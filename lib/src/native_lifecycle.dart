/// The lazy native-binary lifecycle (issue #1, ZHM-V8-000).
///
/// A [MarkdownConversionPort] adapter that needs a native binary must not load
/// it at construction — construction stays cheap and Flutter-free, and a host
/// without the binary can still resolve the port and discover
/// [NativeLifecycle.isInitialized] / call [MarkdownConversionPort.isSupported].
/// [NativeLifecycle] loads the [NativeBackend] on the first [initialize], is
/// idempotent across repeated calls, and retries a failed load on the next
/// attempt so a transient download failure does not permanently poison the
/// port.
library;

import 'markdown_conversion_failure.dart';

/// The seam a native backend is loaded through.
///
/// A platform adapter implements this over `dart:ffi` / a bundled binary; the
/// pure-Dart tests implement it as a counter. The lifecycle owns *when* [load]
/// runs, never *how*.
abstract class NativeBackend {
  /// Loads the native binary. Throws on failure; the lifecycle converts a
  /// thrown error into a [MarkdownFailureKind.nativeUnavailable] failure.
  void load();
}

/// The lazy, idempotent native-binary lifecycle.
class NativeLifecycle {
  /// Creates a lifecycle over [backend].
  NativeLifecycle({required NativeBackend backend}) : _backend = backend;

  final NativeBackend _backend;
  bool _initialized = false;

  /// Whether the native binary has been successfully loaded.
  bool get isInitialized => _initialized;

  /// Loads the native binary once. Repeated calls after a successful load are
  /// no-ops. A failed load leaves the lifecycle uninitialized so the next call
  /// retries.
  ///
  /// Throws a [MarkdownConversionFailure] of kind
  /// [MarkdownFailureKind.nativeUnavailable] when the backend cannot load.
  Future<void> initialize() async {
    if (_initialized) return;
    try {
      _backend.load();
    } on MarkdownConversionFailure {
      rethrow;
    } catch (error) {
      throw MarkdownConversionFailure.nativeUnavailable(
        message: 'Native markdown backend failed to load: $error',
      );
    }
    _initialized = true;
  }
}
