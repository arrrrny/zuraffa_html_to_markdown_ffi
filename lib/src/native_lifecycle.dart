/// The lazy native-binary lifecycle (issue #1, ZHM-V8-000; v8 migration
/// issue #4).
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

import 'package:zuraffa_core/zuraffa_core.dart';

import 'markdown_failures.dart';

/// The seam a native backend is loaded through.
///
/// A platform adapter implements this over `dart:ffi` / a bundled binary; the
/// pure-Dart tests implement it as a counter. The lifecycle owns *when* [load]
/// runs, never *how*.
abstract class NativeBackend {
  /// Loads the native binary. Throws or answers a failed future on failure; the
  /// lifecycle converts a thrown error into a native-unavailable [AppFailure].
  Future<void> load();
}

/// The lazy, idempotent native-binary lifecycle.
class NativeLifecycle {
  /// Creates a lifecycle over the given backend.
  NativeLifecycle(this._backend);

  final NativeBackend _backend;
  bool _initialized = false;
  Future<Result<void, AppFailure>>? _loading;

  /// Whether the native binary has been successfully loaded.
  bool get isInitialized => _initialized;

  /// Loads the native binary once. Repeated calls after a successful load are
  /// no-ops, and concurrent calls share the one in-flight load instead of
  /// starting a second. A failed load leaves the lifecycle uninitialized so the
  /// next call retries.
  ///
  /// Returns an [Err] carrying a native-unavailable [AppFailure] when the
  /// backend cannot load; never throws for a load failure.
  Future<Result<void, AppFailure>> initialize() {
    if (_initialized) {
      return Future.value(const Ok<void, AppFailure>(null));
    }
    final loading = _loading;
    if (loading != null) return loading;
    final attempt = _load();
    _loading = attempt;
    return attempt.whenComplete(() {
      if (identical(_loading, attempt)) _loading = null;
    });
  }

  Future<Result<void, AppFailure>> _load() async {
    try {
      await _backend.load();
    } catch (error) {
      return Err(
        markdownNativeUnavailableFailure(
          message: 'Native markdown backend failed to load: $error',
        ),
      );
    }
    _initialized = true;
    return const Ok<void, AppFailure>(null);
  }
}
