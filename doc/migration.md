# Migration guide — legacy `html_to_markdown_ffi` → v8 port

This package (`zuraffa_html_to_markdown_ffi`, v8) is the Zuraffa-owned
successor to the legacy [`html_to_markdown_ffi`](https://pub.dev/packages/html_to_markdown_ffi)
for the scraper engine (issue #1, ZHM-V8-000). It replaces a legacy native
dependency in domain code with a typed, mockable port on the Zuraffa v8
kernel (`zuraffa_core`).

## Why

ZikZak and the scraper still depend on `html_to_markdown_ffi`. The v8 port
keeps native FFI details out of parser and application domain contracts: domain
code depends on `MarkdownConversionPort`, and the native binary lives behind a
platform adapter.

## What changed

| Legacy (`html_to_markdown_ffi`)            | v8 (`zuraffa_html_to_markdown_ffi`)              |
|--------------------------------------------|--------------------------------------------------|
| `import 'package:html_to_markdown_ffi/html_to_markdown.dart';` | `import 'package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart';` |
| `convert(html, options:, visitor:)`         | `port.convert(id:, html:, maxInputBytes:, context:)` |
| bare exceptions on failure                 | `Result<MarkdownConversionResult, AppFailure>` (typed v8 failures) |
| native binary loaded eagerly / on demand   | lazy, idempotent `NativeLifecycle`               |
| no cancellation                            | cooperative `ZfaContext` cancellation / deadline / budget |
| no size limit                              | per-request `maxInputBytes`                      |
| real native library required for tests     | pure-Dart `MockMarkdownConversionPort` (offline) |
| ad-hoc wiring                              | `HtmlToMarkdownModule implements ZfaModule`      |

## Before (legacy)

```dart
import 'package:html_to_markdown_ffi/html_to_markdown.dart';

final md = convert('<h1>Hi</h1>');
```

## After (v8)

```dart
import 'package:zuraffa_core/zuraffa_core.dart';
import 'package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart';

final MarkdownConversionPort port = MockMarkdownConversionPort(); // or a native adapter
final result = await port.convert(
  id: 'p1',
  html: '<h1>Hi</h1>',
  context: ZfaContext.root(),
);
final md = result.fold((converted) => converted.markdown, (failure) => '');
```

A scraper consumer swaps the import and the call shape; **parser behavior is
unchanged** — the same HTML yields the same Markdown. Cancellation, deadlines
and size limits are opt-in: pass a `ZfaContext` carrying a cancelled
`CancellationToken`/deadline and/or `maxInputBytes` only when the caller wants
them.

## Failure handling

Every operation returns `Result<T, AppFailure>`; an `Err` carries one of the v8
typed failures:

- `CancelledFailure` — the context's cancellation token was cancelled.
- `TimeoutFailure` — the context's deadline elapsed.
- `BoundaryViolationFailure` (code `markdown_input_too_large`) — input exceeded
  `maxInputBytes`; the violation carries the offending byte counts.
- `UnexpectedFailure` (code `markdown_conversion`) — malformed / boundary HTML
  the backend could not convert.
- `UnexpectedFailure` (code `markdown_native_unavailable`) — no native binary
  on this host, or it failed to load.

```dart
final result = await port.convert(id: 'p', html: html, context: context);
switch (result) {
  case Ok(:final value): /* use value.markdown */
  case Err(:final failure): /* branch on failure.code / failure.runtimeType */
}
```

Transport-backed adapters map their platform errors onto the same taxonomy
(`NetworkFailure`, `TimeoutFailure`, `PolicyDeniedFailure`,
`UnauthenticatedFailure`) inside the `Err`.

## Native lifecycle (platform adapters)

A platform adapter loads its native binary through a `NativeBackend` behind
`NativeLifecycle`, which is **lazy** (nothing loads at construction) and
**idempotent** (the binary loads once; a failed load is retried on the next
`initialize`). `NativeBackend.load` is **asynchronous** and `initialize` awaits
it, so the calling isolate can keep working while a slow native download runs
(a synchronous `dlopen` still executes on the isolate that performs it), and
concurrent `initialize` calls share one in-flight load.
`initialize` returns `Result<void, AppFailure>`. The pure-Dart
mock and `UnavailableMarkdownConversionPort` need no lifecycle at all.

## The dart:ffi adapter

`NativeMarkdownConversionPort` is the production adapter over the platform
engine. It loads the binary through `NativeLifecycle` and runs each conversion
through `ZfaComputePool.run`, so an isolate-backed pool executes the native
call off the main isolate. The engine binding frees every native handle
deterministically and attaches a `NativeFinalizer` as the backstop for an
isolate that dies mid-conversion. The input crosses the pool as a record of
plain values: a `DynamicLibrary` is isolate-local, so each isolate opens (and
keeps) its own handle from the path.

## Composition module

`HtmlToMarkdownModule implements ZfaModule` is the v8 bootstrap unit: `id`,
`dependsOn`, `registerDescriptors`, `configure`, `start` and an idempotent
`stop`. Ports are constructor-injected; the module is a descriptor, never a
service locator.

## Testing

- **Pure-Dart tests** (this package's default suite) run with **no native
  download** — `dart test -j 2`. They cover cancellation, malformed HTML,
  oversized input, unavailable binary, repeated init, the module lifecycle and
  the mock.
- **Platform-adapter (native) tests** are explicit and reported separately:
  they require the real binary and are not part of the offline suite. See
  `test/boundary_fixtures_test.dart` for representative malformed/boundary
  fixtures and `test/conversion_port_test.dart` for the contract.

## Mock evidence is not production evidence

The v8 mock uses `MockMarkdownScenario` (nominal / failing / corruptBoundary /
crashAfter) and deterministic ports. Mock evidence does **not** substitute for
named production / visual verification on a real platform adapter.
