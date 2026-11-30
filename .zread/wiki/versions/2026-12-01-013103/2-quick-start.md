This page takes you from an empty `pubspec.yaml` to a working HTML-to-Markdown conversion in a few minutes. You will add the package, run one conversion with the pure-Dart mock, and learn to recognize the four structured failures the port can return. No native binary, no download, and no Flutter SDK are required for anything on this page — the package is deliberately Flutter-free so a CLI, server, or worker can depend on it.

Sources: [pubspec.yaml](pubspec.yaml#L1-L11)

## Before You Begin

The package targets the Dart SDK and takes a single runtime dependency on `zuraffa`, which supplies the v8 primitives `CancelToken` and `MockScenarioPolicy`. Because nothing in the library imports `dart:ffi` at the contract level, `dart pub get` is the entire setup step — there is no platform-specific build, no prebuilt binary fetch, and no code generation.

| Requirement | Version | Why you need it |
| --- | --- | --- |
| Dart SDK | `^3.11.0` | Language features used by the port and mock |
| `zuraffa` | `8.0.0-dev.1` | Provides `CancelToken` for cooperative cancellation |
| Flutter | Not required | The package stays Flutter-free by design |
| Native binary | Not required to start | The mock converts HTML in pure Dart |

Sources: [pubspec.yaml](pubspec.yaml#L21-L29)

## Step 1 — Add the Dependency

Add the package to your application's `pubspec.yaml` alongside the `zuraffa` dependency it already resolves against, then run `dart pub get`. Library packages intentionally do not commit a lockfile, so the consuming application owns the resolved dependency graph.

```yaml
dependencies:
  zuraffa: 8.0.0-dev.1
  zuraffa_html_to_markdown_ffi: ^8.0.0-dev.1
```

Sources: [.gitignore](.gitignore#L5-L7), [pubspec.yaml](pubspec.yaml#L24-L29)

## Step 2 — Import the Single Library File

Everything you need is re-exported from one entry point, so there is exactly one import to remember. The seven exported source files cover the port contract, the request and result models, the failure taxonomy, the mock, the native lifecycle, and the unavailable fallback.

```dart
import 'package:zuraffa/zuraffa.dart';
import 'package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart';
```

The `zuraffa` import is needed only when you touch `CancelToken`; the conversion API itself comes entirely from the second import.

Sources: [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L31-L37)

## Step 3 — Run Your First Conversion

Construct a `MockMarkdownConversionPort` and call `convert`. The two required arguments are `id`, a label echoed back in the result and in failure messages, and `html`, the markup to convert. The mock's `isSupported` always returns `true`, so this code runs identically on any host.

```dart
final port = MockMarkdownConversionPort();

final result = await port.convert(
  id: 'scrape-1',
  html: '<h1>Product</h1><p>Price: <b>\$9.99</b></p>'
      '<ul><li>Fast</li><li>Cheap</li></ul>',
);

print(result.markdown);
```

The mock renders a deliberately small HTML subset — headings, paragraphs, line breaks, links, images, list items, and inline code — and skips `head`, `title`, `script`, and `style` content. Unknown tags are dropped while their inner text is preserved, which is why real-world pages degrade gracefully rather than throwing.

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L151-L162), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L193-L204), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L244-L247)

## How a Single Call Flows

Before adding cancellation or size limits, it helps to see the order in which the port evaluates your input. The sequence below is the mock's execution path, and it mirrors the contract every adapter must honor: cancellation is checked first, then the size limit, and only then does rendering begin.

```mermaid
flowchart TD
    A["port.convert(id, html)"] --> B{"cancelToken cancelled?"}
    B -- "yes" --> C["throw cancelled<br/>recoverable: true"]
    B -- "no" --> D["build MarkdownConversionRequest"]
    D --> E["byteLength = utf8.encode(html).length"]
    E --> F{"bytes > effectiveLimit?"}
    F -- "yes" --> G["throw inputTooLarge<br/>recoverable: false"]
    F -- "no" --> H["_render(html, cancelToken)"]
    H --> I{"cancelled mid-render?"}
    I -- "yes" --> C
    I -- "no" --> J["MarkdownConversionResult(markdown, id)"]
```

Two details in that diagram surprise most first-time callers. The size check measures **UTF-8 bytes**, not characters, so a page of accented or CJK text consumes more of the budget than its length suggests. And the effective limit is resolved as `request.maxInputBytes ?? port.maxInputBytes`, meaning a per-request value always wins — even when it equals the 10 MiB default, which is a documented regression fix rather than an accident.

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L99-L130), [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L28-L32), [conversion_port_test.dart](test/conversion_port_test.dart#L136-L151)

## The API at a Glance

Four types cover the entire surface. Learn these and you can read any code written against this package.

| Type | Role | Members you will actually use |
| --- | --- | --- |
| `MarkdownConversionPort` | The abstract contract every backend implements | `convert({id, html, maxInputBytes, cancelToken})`, `isSupported()` |
| `MarkdownConversionRequest` | Input value object built internally from your arguments | `html`, `maxInputBytes`, `byteLength`, `defaultMaxInputBytes` |
| `MarkdownConversionResult` | Successful output | `markdown`, `metadata`, `id` |
| `MarkdownConversionFailure` | The only thing `convert` ever throws | `kind`, `message`, `id`, `recoverable`, `cancelReason`, `inputBytes`, `limitBytes` |

Note that `metadata` is nullable and the mock never populates it; treat it as an adapter-supplied extra rather than a guaranteed field.

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L18-L42), [markdown_conversion_result.dart](lib/src/markdown_conversion_result.dart#L5-L20)

## Step 4 — Handle Failures by Kind

A conversion never throws a bare exception. Every failure is a `MarkdownConversionFailure` carrying a machine-readable `kind` you branch on, plus a `recoverable` flag that tells a retry loop whether re-running the identical call could succeed. Cancellation and native-unavailability are marked recoverable; oversized input and conversion errors are not.

| `MarkdownFailureKind` | Trigger | `recoverable` | Extra fields populated |
| --- | --- | --- | --- |
| `cancelled` | The `CancelToken` was cancelled | `true` | `cancelReason` |
| `inputTooLarge` | Input exceeded the limit before conversion | `false` | `inputBytes`, `limitBytes` |
| `conversion` | Malformed or unconvertible HTML | `false` | none |
| `nativeUnavailable` | No native binary on this host, or load failed | `true` | none |

The idiomatic consumer wraps the call once and switches on `kind`:

```dart
try {
  final result = await port.convert(id: 'scrape-1', html: html);
  print(result.markdown);
} on MarkdownConversionFailure catch (failure) {
  switch (failure.kind) {
    case MarkdownFailureKind.cancelled:
      break; // Aborted on purpose; do not retry.
    case MarkdownFailureKind.inputTooLarge:
      print('${failure.inputBytes} > ${failure.limitBytes} bytes');
    case MarkdownFailureKind.conversion:
      print('Unconvertible input for ${failure.id}');
    case MarkdownFailureKind.nativeUnavailable:
      break; // Retryable once a backend is loadable.
  }
}
```

Sources: [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L12-L24), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L60-L98)

## Step 5 — Pick the Right Port for Your Stage

Only two concrete ports ship in this repository. A native-backed adapter lives outside it, behind the `NativeBackend` seam, which is precisely why your calling code never changes when you swap implementations.

| Port | `isSupported()` | Best for | Cost |
| --- | --- | --- | --- |
| `MockMarkdownConversionPort` | `true` | Unit tests, local iteration, offline CI | Pure Dart, deterministic, zero setup |
| `UnavailableMarkdownConversionPort` | `false` | Graceful degradation on unsupported hosts | Returns `nativeUnavailable` instead of crashing |
| Your own adapter over `NativeBackend` | Depends on load | Production conversion | Must implement `NativeBackend.load()` |

Wire production code against the abstract type, not a concrete class, and the choice becomes a one-line change at the composition root:

```dart
const MarkdownConversionPort port = UnavailableMarkdownConversionPort();
```

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L22-L24), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L17-L35), [native_lifecycle.dart](lib/src/native_lifecycle.dart#L15-L24)

## Step 6 — Add Cancellation and a Size Bound

Both controls are opt-in and independent. Pass a `CancelToken` to make a slow conversion abortable, and pass `maxInputBytes` to tighten the limit for a page you know is small. Omit `maxInputBytes` and the port falls back to its own configured limit, which defaults to 10 MiB.

```dart
final token = CancelToken();
final result = await port.convert(
  id: 'scrape-1',
  html: html,
  maxInputBytes: 1024 * 1024,
  cancelToken: token,
);
```

Cancellation is **cooperative**: the mock checks the token between render steps and between 16-character text chunks, so pair it with a non-zero `chunkDelay` when you want to exercise a mid-flight abort in a test.

Sources: [scraper_consumer.dart](example/scraper_consumer.dart#L23-L30), [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L16-L26), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L132-L149)

## Verify the Setup

Two commands confirm the installation is healthy. The example prints converted Markdown to stdout, and the contract test suite runs entirely in-process with no native download.

```bash
dart run example/scraper_consumer.dart
dart test
```

If `dart test` reports the mock converting `<h1>Hello</h1><p>World</p>` into output containing `# Hello`, your environment matches what the package expects.

Sources: [scraper_consumer.dart](example/scraper_consumer.dart#L9-L9), [conversion_port_test.dart](test/conversion_port_test.dart#L38-L56), [pubspec.yaml](pubspec.yaml#L31-L33)

## Project Layout

The repository is small enough to hold in your head. `lib/src/` holds one contract or adapter per file, `example/` holds a single runnable consumer, and `test/fixtures/` holds the malformed-input HTML used by the boundary tests.

```
zuraffa_html_to_markdown_ffi/
├── lib/
│   ├── zuraffa_html_to_markdown_ffi.dart   # Single public entry point
│   └── src/
│       ├── markdown_conversion_port.dart            # The abstract contract
│       ├── markdown_conversion_request.dart         # Input + byte sizing
│       ├── markdown_conversion_result.dart          # Successful output
│       ├── markdown_conversion_failure.dart         # Failure taxonomy
│       ├── mock_markdown_conversion_port.dart       # Pure-Dart backend
│       ├── native_lifecycle.dart                    # Lazy, idempotent load
│       └── unavailable_markdown_conversion_port.dart# Degradation fallback
├── example/
│   └── scraper_consumer.dart               # Runnable first conversion
└── test/
    ├── conversion_port_test.dart           # Contract tests
    ├── boundary_fixtures_test.dart         # Malformed-input tests
    └── fixtures/                           # malformed_*.html inputs
```

Sources: [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L1-L37), [conversion_port_test.dart](test/conversion_port_test.dart#L1-L20)

## Where to Go Next

You now have a working conversion path and a mental model of the contract. The catalog continues in three directions depending on what you are trying to accomplish. If you want to see the mock and cancellation controls exercised end to end as a runnable program, continue to [Running the Scraper Consumer Example](3-running-the-scraper-consumer-example). If you are arriving from the legacy `html_to_markdown_ffi` package and need a drop-in replacement, read [Migrating from Legacy html_to_markdown_ffi](4-migrating-from-legacy-html_to_markdown_ffi). If you want the reasoning behind the design — why the port is platform-neutral and how `dart:ffi` stays hidden — go to [Platform-Neutral Port Architecture](5-platform-neutral-port-architecture) and [The MarkdownConversionPort Contract](7-the-markdownconversionport-contract). For a wider view of the package's purpose and scope, return to [Overview](1-overview).