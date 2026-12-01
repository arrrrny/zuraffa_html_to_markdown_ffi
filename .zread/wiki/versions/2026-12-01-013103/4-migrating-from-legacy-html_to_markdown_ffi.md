This page is the swap manual for moving off the legacy [`html_to_markdown_ffi`](https://pub.dev/packages/html_to_markdown_ffi) package and onto the v8 `MarkdownConversionPort` exposed by `zuraffa_html_to_markdown_ffi`. It covers the dependency change, the import change, the new call shape, the translation of failure handling, the native-loading seam, and the test suite — in the order you will actually perform them. The single guarantee that makes the swap safe is stated up front and never changes: **the same HTML yields the same Markdown**, because only the call shape moves, not the parser.

Sources: [migration.md](docs/migration.md#L1-L6), [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L1-L28)

## Why the Swap Exists

The legacy package is a native FFI dependency that ZikZak and the scraper reference directly, which means `dart:ffi` details leak into parser and application domain contracts. The v8 port (issue #1, ZHM-V8-000) inverts that relationship: domain code depends on the abstract `MarkdownConversionPort`, and the native binary lives behind a platform adapter that the domain never names. Everything else in this migration — typed failures, cancellation, size limits, the offline mock — is a consequence of that one inversion.

Sources: [migration.md](docs/migration.md#L8-L13), [pubspec.yaml](pubspec.yaml#L1-L11)

The table below is the complete surface of the change. If a concern is not listed here, it did not move.

| Legacy (`html_to_markdown_ffi`) | v8 (`zuraffa_html_to_markdown_ffi`) |
|---|---|
| `import 'package:html_to_markdown_ffi/html_to_markdown.dart';` | `import 'package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart';` |
| `convert(html, options:, visitor:)` | `port.convert(id:, html:, maxInputBytes:, cancelToken:)` |
| Bare exceptions on failure | Typed `MarkdownConversionFailure` carrying a `MarkdownFailureKind` |
| Native binary loaded eagerly / on demand | Lazy, idempotent `NativeLifecycle` |
| No cancellation | Cooperative `CancelToken` |
| No size limit | Per-request `maxInputBytes` |
| Real native library required for tests | Pure-Dart `MockMarkdownConversionPort`, offline |

Sources: [migration.md](docs/migration.md#L15-L25)

## Before and After

The legacy call is a top-level function returning a bare string; the v8 call is a method on a port returning a result object. That is the entire mechanical diff.

```dart
// Before — legacy
import 'package:html_to_markdown_ffi/html_to_markdown.dart';

final md = convert('<h1>Hi</h1>');
```

```dart
// After — v8
import 'package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart';

final port = MyNativeMarkdownPort();          // a platform adapter, or:
final port = MockMarkdownConversionPort();    // pure-Dart, no native binary
final result = await port.convert(id: 'p1', html: '<h1>Hi</h1>');
final md = result.markdown;
```

| Concern | Legacy | v8 |
|---|---|---|
| Import | `html_to_markdown.dart` | Single barrel `zuraffa_html_to_markdown_ffi.dart` |
| Call | `convert(html, options:, visitor:)` | `port.convert(id:, html:, maxInputBytes:, cancelToken:)` |
| Return | Markdown string | `MarkdownConversionResult` with `.markdown` |
| Failure | Bare exception | `MarkdownConversionFailure` with `.kind` |
| Cancellation | None | Opt-in `CancelToken` |
| Size bound | None | Opt-in `maxInputBytes` |
| Test backend | Real native library | Pure-Dart mock |

Sources: [migration.md](docs/migration.md#L27-L49), [markdown_conversion_result.dart](lib/src/markdown_conversion_result.dart#L4-L21)

Two properties of the v8 call are worth internalizing before you edit code: cancellation and size limits are **opt-in**, so a minimal migration passes neither and behaves like the legacy call, and the v8 contract has no `options:` or `visitor:` parameters — the knobs it exposes are exactly `maxInputBytes` and `cancelToken`.

Sources: [migration.md](docs/migration.md#L46-L49), [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L26-L42)

## The Migration Path

The flow below assumes a Dart project that currently resolves the legacy package and calls `convert` somewhere in its scraper or parser layer. Each node is a step you can complete and verify independently.

```mermaid
flowchart TD
    A["Project depends on legacy html_to_markdown_ffi"] --> B["Step 1: swap pubspec dependency"]
    B --> C["Step 2: swap the import"]
    C --> D["Step 3: choose a port at the composition root"]
    D --> E{"Native binary on this host?"}
    E -- "yes" --> F["Native adapter over NativeBackend"]
    E -- "no / tests" --> G["MockMarkdownConversionPort"]
    E -- "no / degrade" --> H["UnavailableMarkdownConversionPort"]
    F --> I["Step 4: change call shape to port.convert(id:, html:)"]
    G --> I
    H --> I
    I --> J["Step 5: replace bare catch with kind switch"]
    J --> K["Step 6: run offline test suite"]
    K --> L["Verify: same HTML, same Markdown"]
```

Sources: [migration.md](docs/migration.md#L15-L49), [scraper_consumer.dart](example/scraper_consumer.dart#L13-L34)

## Step 1 — Replace the Dependency

Remove `html_to_markdown_ffi` from your `pubspec.yaml` and add `zuraffa_html_to_markdown_ffi` at the v8 line. The package is Flutter-free and takes a single runtime dependency on `zuraffa` `8.0.0-dev.1`, which supplies the shared v8 primitives (`CancelToken`, `MockScenarioPolicy`); it targets Dart SDK `^3.11.0`.

```yaml
dependencies:
  zuraffa: 8.0.0-dev.1
  zuraffa_html_to_markdown_ffi: ^8.0.0-dev.1
```

Sources: [pubspec.yaml](pubspec.yaml#L12-L33)

## Step 2 — Swap the Import

There is exactly one import to change, because the library barrel re-exports the entire public API — the port contract, the request and result models, the failure taxonomy, the mock, the lifecycle, and the unavailable fallback — from a single file.

| Legacy import | v8 import |
|---|---|
| `package:html_to_markdown_ffi/html_to_markdown.dart` | `package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart` |

Sources: [migration.md](docs/migration.md#L19-L19), [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L31-L37)

## Step 3 — Choose a Port

The legacy package loaded its native binary eagerly or on demand at the call site; v8 resolves a **port** once at the composition root and passes it down. Because every backend implements the same two-method contract, this choice is a one-line change and is invisible to the parser.

```mermaid
flowchart TD
    A["Composition root needs a MarkdownConversionPort"] --> B{"What can this host do?"}
    B -- "Native binary loadable" --> C["Your adapter over NativeBackend"]
    B -- "Offline / unit test / CI" --> D["MockMarkdownConversionPort"]
    B -- "Unknown or unsupported host" --> E["UnavailableMarkdownConversionPort"]
    C --> F["isSupported() reflects load state"]
    D --> G["isSupported() is always true"]
    E --> H["isSupported() is false; convert throws nativeUnavailable"]
```

| Port | `isSupported()` | Use it when | Cost |
|---|---|---|---|
| `MockMarkdownConversionPort` | `true` | Unit tests, local iteration, offline CI | Pure Dart, deterministic, zero setup |
| `UnavailableMarkdownConversionPort` | `false` | Graceful degradation on a host without the binary | Returns `nativeUnavailable` instead of crashing |
| Your adapter over `NativeBackend` | Depends on load | Production conversion | Must implement `NativeBackend.load()` |

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L22-L24), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L23-L48), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L16-L36), [native_lifecycle.dart](lib/src/native_lifecycle.dart#L15-L24)

## Step 4 — Change the Call Shape

The legacy `convert(html, options:, visitor:)` becomes `port.convert(...)`, and the returned string becomes `result.markdown`. Note that `MarkdownConversionRequest` is **not** constructed by callers — adapters build it internally from the arguments you pass, which is why the migration touches only the call site.

| Parameter | Required | Effect |
|---|---|---|
| `id` | Yes | Labels the call in results and failure messages; new in v8 |
| `html` | Yes | The markup to convert |
| `maxInputBytes` | No | Per-request byte bound; `null` falls back to the port's configured limit (default 10 MiB) |
| `cancelToken` | No | Cooperatively aborts the conversion when cancelled |

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L37-L42), [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L11-L32), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L57-L60)

## Step 5 — Translate Failure Handling

Legacy `catch` blocks that handled bare exceptions collapse into a single `on MarkdownConversionFailure` with a `switch` on `kind`. The `recoverable` flag tells a retry loop whether re-running the identical call can succeed, so it replaces the ad-hoc "should I retry?" logic a legacy caller had to invent.

| `MarkdownFailureKind` | Trigger | `recoverable` | Migration action |
|---|---|---|---|
| `cancelled` | The `CancelToken` was cancelled | `true` | Skip the page; do not retry |
| `inputTooLarge` | Input exceeded `maxInputBytes` before conversion | `false` | Trim or split the page, or raise the limit |
| `conversion` | Malformed / boundary HTML the backend could not convert | `false` | Log and skip the page |
| `nativeUnavailable` | No native binary on this host, or it failed to load | `true` | Degrade, or retry once a backend is loadable |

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

Sources: [migration.md](docs/migration.md#L51-L71), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L11-L24), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L60-L98)

## Step 6 — Move Native Loading Behind the Lifecycle

If your adapter needs a native binary, it must not load it at construction. `NativeLifecycle` loads the `NativeBackend` on the first `initialize()`, is idempotent across repeated calls, and retries a failed load on the next attempt so a transient download failure does not permanently poison the port. The pure-Dart mock and `UnavailableMarkdownConversionPort` need no lifecycle at all, which is why offline tests never touch this seam.

Sources: [migration.md](docs/migration.md#L73-L79), [native_lifecycle.dart](lib/src/native_lifecycle.dart#L1-L56)

## Step 7 — Port the Tests

This is the step that changes your CI shape most. The legacy suite required the real native library; the v8 default suite runs with **no native download** and covers cancellation, malformed HTML, oversized input, unavailable binary, repeated init, and the mock. Platform-adapter (native) tests are explicit, require the real binary, and are reported separately.

| Test concern | Where it lives | How it runs |
|---|---|---|
| Port contract, cancellation, size limits, lifecycle | `test/conversion_port_test.dart` | `dart test -j 2`, offline |
| Malformed / boundary HTML fixtures | `test/boundary_fixtures_test.dart` + `test/fixtures/` | `dart test -j 2`, offline |
| Real native adapter behavior | Platform-adapter suite (outside this repo) | Explicit, reported separately |

Sources: [migration.md](docs/migration.md#L81-L89), [conversion_port_test.dart](test/conversion_port_test.dart#L1-L15), [boundary_fixtures_test.dart](test/boundary_fixtures_test.dart#L1-L13)

## Verify the Migration

Run the bundled consumer and the offline suite; both are designed to pass with no native binary present.

```bash
dart run example/scraper_consumer.dart
dart test -j 2
```

| Symptom | Likely cause | Resolution |
|---|---|---|
| Import unresolved after the swap | Legacy dependency removed but import not updated | Point the import at the v8 barrel file |
| `nativeUnavailable` on a previously working host | The host has no loadable binary | Wire `UnavailableMarkdownConversionPort` to degrade, or fix the adapter load |
| `inputTooLarge` on pages that used to convert | The legacy path had no size bound | Raise `maxInputBytes`, or trim/split the page |
| Output differs from the legacy string | Fragment edited, or a mock-only subset | Compare against the same HTML; mock rendering is a documented subset |
| Native tests fail in CI | The offline suite was replaced, not extended | Keep native tests explicit and separate from the default run |

Sources: [scraper_consumer.dart](example/scraper_consumer.dart#L9-L34), [migration.md](docs/migration.md#L81-L95)

## What Does Not Change — and the One Caveat

Parser behavior is unchanged: a scraper consumer swaps the import and the call shape, and the same HTML produces the same Markdown. The one caveat to carry into production is that **mock evidence is not production evidence** — the v8 mock replays `MockScenarioPolicy` scenarios (nominal / failing / corruptBoundary / crashAfter) deterministically, and that does not substitute for named production or visual verification on a real platform adapter.

Sources: [migration.md](docs/migration.md#L46-L49), [migration.md](docs/migration.md#L91-L95)

## Where to Go Next

Having completed the swap, the catalog's Deep Dive sections explain the contract you now depend on and the behaviors you just opted into:

1. [Platform-Neutral Port Architecture](5-platform-neutral-port-architecture) — why the port sits at the center.
2. [The MarkdownConversionPort Contract](7-the-markdownconversionport-contract) — the full two-method contract.
3. [Conversion Request and Result Models](8-conversion-request-and-result-models) — the shapes your call now exchanges.
4. [Per-Request Input Sizing and UTF-8 Byte Limits](9-per-request-input-sizing-and-utf-8-byte-limits) — how `maxInputBytes` is measured.
5. [Cooperative Cancellation with CancelToken](10-cooperative-cancellation-with-canceltoken) — how a mid-flight abort works.
6. [Structured Failures and Recovery Semantics](11-structured-failures-and-recovery-semantics) — the `kind` / `recoverable` model in depth.
7. [Lazy and Idempotent Native Binary Initialization](12-lazy-and-idempotent-native-binary-initialization) — the adapter lifecycle.
8. [Graceful Degradation via the Unavailable Port](13-graceful-degradation-via-the-unavailable-port) — the no-backend path.
9. [Contract Tests and Malformed Input Boundary Fixtures](16-contract-tests-and-malformed-input-boundary-fixtures) — the offline suite you now run.