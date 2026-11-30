# Migration guide — legacy `html_to_markdown_ffi` → v8 port

This package (`zuraffa_html_to_markdown_ffi`, v8) is the Zuraffa-owned
successor to the legacy [`html_to_markdown_ffi`](https://pub.dev/packages/html_to_markdown_ffi)
for the scraper engine (issue #1, ZHM-V8-000). It replaces a legacy native
dependency in domain code with a typed, mockable port.

## Why

ZikZak and the scraper still depend on `html_to_markdown_ffi`. The v8 port
keeps native FFI details out of parser and application domain contracts: domain
code depends on `MarkdownConversionPort`, and the native binary lives behind a
platform adapter.

## What changed

| Legacy (`html_to_markdown_ffi`)            | v8 (`zuraffa_html_to_markdown_ffi`)              |
|--------------------------------------------|--------------------------------------------------|
| `import 'package:html_to_markdown_ffi/html_to_markdown.dart';` | `import 'package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart';` |
| `convert(html, options:, visitor:)`         | `port.convert(id:, html:, maxInputBytes:, cancelToken:)` |
| bare exceptions on failure                 | typed `MarkdownConversionFailure` (a `MarkdownFailureKind`) |
| native binary loaded eagerly / on demand   | lazy, idempotent `NativeLifecycle`               |
| no cancellation                            | cooperative `CancelToken`                        |
| no size limit                              | per-request `maxInputBytes`                      |
| real native library required for tests     | pure-Dart `MockMarkdownConversionPort` (offline) |

## Before (legacy)

```dart
import 'package:html_to_markdown_ffi/html_to_markdown.dart';

final md = convert('<h1>Hi</h1>');
```

## After (v8)

```dart
import 'package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart';

final port = MyNativeMarkdownPort();          // a platform adapter, or:
final port = MockMarkdownConversionPort();    // pure-Dart, no native binary
final result = await port.convert(id: 'p1', html: '<h1>Hi</h1>');
final md = result.markdown;
```

A scraper consumer swaps the import and the call shape; **parser behavior is
unchanged** — the same HTML yields the same Markdown. Cancellation and size
limits are opt-in: pass a `CancelToken` and/or `maxInputBytes` only when the
caller wants them.

## Failure handling

Every failure is a `MarkdownConversionFailure` with a `kind`:

- `cancelled` — the `CancelToken` was cancelled (recoverable).
- `inputTooLarge` — input exceeded `maxInputBytes` (carries `inputBytes` / `limitBytes`).
- `conversion` — malformed / boundary HTML the backend could not convert.
- `nativeUnavailable` — no native binary on this host, or it failed to load (recoverable).

```dart
try {
  final r = await port.convert(id: 'p', html: html);
} on MarkdownConversionFailure catch (f) {
  switch (f.kind) {
    case MarkdownFailureKind.cancelled: /* skip */ break;
    case MarkdownFailureKind.inputTooLarge: /* trim / split */ break;
    case MarkdownFailureKind.conversion: /* log + skip page */ break;
    case MarkdownFailureKind.nativeUnavailable: /* degrade */ break;
  }
}
```

## Native lifecycle (platform adapters)

A platform adapter loads its native binary through a `NativeBackend` behind
`NativeLifecycle`, which is **lazy** (nothing loads at construction) and
**idempotent** (the binary loads once; a failed load is retried on the next
`initialize`). The pure-Dart mock and `UnavailableMarkdownConversionPort` need
no lifecycle at all.

## Testing

- **Pure-Dart tests** (this package's default suite) run with **no native
  download** — `dart test -j 2`. They cover cancellation, malformed HTML,
  oversized input, unavailable binary, repeated init, and the mock.
- **Platform-adapter (native) tests** are explicit and reported separately:
  they require the real binary and are not part of the offline suite. See
  `test/boundary_fixtures_test.dart` for representative malformed/boundary
  fixtures and `test/conversion_port_test.dart` for the contract.

## Mock evidence is not production evidence

The v8 mock uses `MockScenarioPolicy` (nominal / failing / corruptBoundary /
crashAfter) and deterministic ports. Mock evidence does **not** substitute for
named production / visual verification on a real platform adapter.