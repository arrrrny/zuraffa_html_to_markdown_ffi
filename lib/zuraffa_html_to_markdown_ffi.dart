/// zuraffa_html_to_markdown_ffi — the Zuraffa-owned v8 markdown conversion
/// port (issue #1, ZHM-V8-000; v8 migration issue #4).
///
/// The successor to the legacy `html_to_markdown_ffi` for the scraper engine.
/// This library exposes a typed, mockable conversion port
/// ([MarkdownConversionPort]) with:
///
/// - **Cancellation and deadlines** — a [ZfaContext] cooperatively aborts a
///   conversion, surfacing the typed [AppFailure] it selected
///   ([CancelledFailure], [TimeoutFailure] or [PolicyDeniedFailure]).
/// - **Size limits** — input beyond [MarkdownConversionRequest.maxInputBytes]
///   is rejected before conversion with a [BoundaryViolationFailure].
/// - **Lazy native-binary lifecycle** — [NativeLifecycle] loads the native
///   backend on first use, idempotently, and retries a failed load on the next
///   attempt.
/// - **Structured failures** — every operation returns
///   `Result<T, AppFailure>`: a typed failure in the v8 taxonomy, never a
///   bare exception.
/// - **A pure-Dart mock** — [MockMarkdownConversionPort] converts HTML with no
///   native library and no download, so contract tests run offline.
/// - **A composition module** — [HtmlToMarkdownModule] plugs the capability
///   into the v8 bootstrap as a [ZfaModule], with constructor-injected ports.
///
/// Native FFI details stay behind the port: parser and application domain
/// contracts depend on [MarkdownConversionPort], never on `dart:ffi`.
///
/// A scraper consumer replaces
/// `package:html_to_markdown_ffi/html_to_markdown.dart` with this library's
/// port without changing parser behavior — see `doc/migration.md`.
library;

export 'src/html_to_markdown_module.dart';
export 'src/markdown_conversion_port.dart';
export 'src/markdown_conversion_request.dart';
export 'src/markdown_conversion_result.dart';
export 'src/mock_markdown_conversion_port.dart';
export 'src/native_lifecycle.dart';
export 'src/native_markdown_conversion_port.dart';
export 'src/unavailable_markdown_conversion_port.dart';
