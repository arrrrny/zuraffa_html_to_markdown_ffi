Welcome to **zuraffa_html_to_markdown_ffi** — the Zuraffa-owned v8 successor to the legacy `html_to_markdown_ffi` package. This page is your map of the whole project: what problem it solves, how its pieces fit together, and the order in which to read the rest of the wiki. If you are a beginner, read this page first, then follow the guided path at the bottom. The single most important idea to carry forward is that this package is a **contract package**: it defines a typed, mockable *port* for turning HTML into Markdown, while the messy native `dart:ffi` details stay hidden behind that port so the rest of your application never depends on them directly.

Sources: [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L1-L29), [pubspec.yaml](pubspec.yaml#L1-L18)

## What This Package Is (and Why It Exists)

The package was created to replace a legacy native dependency inside the Zuraffa scraper engine without changing how pages are parsed. In the legacy world, application code imported a top-level `convert(html)` function and caught bare exceptions; in the v8 world, application code depends on a `MarkdownConversionPort` object and receives **structured, typed failures**. The package is deliberately **Flutter-free** so that a CLI tool, a server, or a background worker can all depend on it, and it declares exactly one runtime dependency — the `zuraffa` v8 primitives package that supplies `CancelToken`, the failure taxonomy, and mock scenario policies. The version is `8.0.0-dev.1` and it targets the Dart SDK `^3.11.0`.

Sources: [pubspec.yaml](pubspec.yaml#L12-L33), [migration.md](docs/migration.md#L1-L14)

## The Architecture at a Glance

Before reading the diagram, one prerequisite concept: this project follows a **hexagonal (ports-and-adapters)** style. A *port* is a stable contract written in plain Dart; an *adapter* is a concrete implementation that plugs into that contract. The diagram below shows the port in the center, the three concrete implementations that satisfy it (a pure-Dart mock, a graceful "unavailable" fallback, and a native-backed adapter built on a lazy lifecycle), and the failure type that every path funnels into. Read it left-to-right: callers depend only on the port, never on `dart:ffi`.

```mermaid
graph LR
    Caller["Scraper / App Code"] --> Port["MarkdownConversionPort<br/>(the contract)"]
    Port --> Mock["MockMarkdownConversionPort<br/>(pure-Dart, offline)"]
    Port --> Unavail["UnavailableMarkdownConversionPort<br/>(no backend)"]
    Port --> Native["Native adapter<br/>(platform-specific)"]
    Native --> Lifecycle["NativeLifecycle<br/>(lazy + idempotent)"]
    Lifecycle --> Backend["NativeBackend<br/>(dart:ffi seam)"]
    Mock --> Failure["MarkdownConversionFailure<br/>(typed, never bare)"]
    Unavail --> Failure
    Native --> Failure
```

The contract itself is intentionally tiny — two methods: `isSupported()` reports whether a conversion can run at all, and `convert(...)` performs one conversion given an `id`, the `html`, an optional per-request `maxInputBytes`, and an optional `CancelToken`. Everything a caller needs flows through those named parameters, and every failure is thrown as a `MarkdownConversionFailure` carrying a machine-readable `MarkdownFailureKind`.

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L17-L43), [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L31-L37)

## Feature Summary

The table below summarizes the five capabilities the package advertises, the type that delivers each one, and where a beginner can read more. Treat this as your index into the Deep Dive catalog.

| Capability | Delivered By | What It Means for You | Learn More |
|------------|--------------|-----------------------|------------|
| Typed conversion contract | `MarkdownConversionPort` | Your code depends on one stable interface, not on FFI | [The MarkdownConversionPort Contract](7-the-markdownconversionport-contract) |
| Cooperative cancellation | `CancelToken` + `convert(...)` | A slow scrape can be aborted mid-flight and reported as `cancelled` | [Cooperative Cancellation with CancelToken](10-cooperative-cancellation-with-canceltoken) |
| Per-request size limits | `MarkdownConversionRequest.maxInputBytes` | Oversized input is rejected *before* conversion with `inputTooLarge` | [Per-Request Input Sizing and UTF-8 Byte Limits](9-per-request-input-sizing-and-utf-8-byte-limits) |
| Structured failures | `MarkdownConversionFailure` + `MarkdownFailureKind` | No bare exceptions — branch on a `kind` and a `recoverable` flag | [Structured Failures and Recovery Semantics](11-structured-failures-and-recovery-semantics) |
| Lazy native lifecycle | `NativeLifecycle` + `NativeBackend` | The native binary loads once, on first use, and retries after a failure | [Lazy and Idempotent Native Binary Initialization](12-lazy-and-idempotent-native-binary-initialization) |
| Offline testability | `MockMarkdownConversionPort` | Contract tests run with no native library and no download | [Deterministic HTML Subset Rendering in the Mock Port](14-deterministic-html-subset-rendering-in-the-mock-port) |

Sources: [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L4-L24), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L11-L24)

## Project Structure

The repository separates the public contract, its concrete implementations, an example consumer, and the test suite into clear regions. The library barrel file re-exports exactly seven source files, which together form the entire public API surface.

```
zuraffa_html_to_markdown_ffi/
├── lib/
│   ├── zuraffa_html_to_markdown_ffi.dart   # barrel: exports the public API
│   └── src/
│       ├── markdown_conversion_port.dart          # the contract (abstract class)
│       ├── markdown_conversion_request.dart       # input + size limit
│       ├── markdown_conversion_result.dart        # successful output
│       ├── markdown_conversion_failure.dart       # typed failures + kinds
│       ├── native_lifecycle.dart                  # lazy/idempotent loader
│       ├── mock_markdown_conversion_port.dart     # pure-Dart offline port
│       └── unavailable_markdown_conversion_port.dart  # graceful fallback
├── example/
│   └── scraper_consumer.dart    # runnable consumer (dart run ...)
├── test/
│   ├── conversion_port_test.dart        # contract tests (offline)
│   ├── boundary_fixtures_test.dart      # malformed-input fixtures
│   └── fixtures/                        # malformed_*.html samples
├── docs/migration.md            # legacy → v8 migration guide
├── pubspec.yaml                 # deps, SDK, topics
└── analysis_options.yaml        # strict lints + public_member_api_docs
```

Sources: [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L31-L37), [analysis_options.yaml](analysis_options.yaml#L1-L17)

## A First Taste in Code

The fastest way to build intuition is the bundled example, which shows a scraper replacing the legacy import with the v8 port. Notice three beginner-friendly points: the concrete choice here is the pure-Dart `MockMarkdownConversionPort` (so it runs anywhere with no native binary), the call is now `port.convert(id:, html:, ...)` instead of a bare `convert(html)`, and cancellation plus size limits are *opt-in* named parameters you pass only when you want them.

```dart
final MarkdownConversionPort port = MockMarkdownConversionPort();

final result = await port.convert(
  id: 'scrape-1',
  html: '<h1>Product</h1><p>Price: <b>$9.99</b></p>',
  maxInputBytes: 1024 * 1024,
  cancelToken: CancelToken(),
);

print(result.markdown);
```

Sources: [scraper_consumer.dart](example/scraper_consumer.dart#L13-L34), [migration.md](docs/migration.md#L35-L49)

## How to Read This Wiki

The catalog is organized into two halves. Start with **Get Started** to become productive, then move into **Deep Dive** only when you need the *why* behind a specific behavior. The recommended beginner progression is:

1. [Quick Start](2-quick-start) — install, import, and run your first conversion.
2. [Running the Scraper Consumer Example](3-running-the-scraper-consumer-example) — execute the bundled example end-to-end.
3. [Migrating from Legacy html_to_markdown_ffi](4-migrating-from-legacy-html_to_markdown_ffi) — swap the old dependency for the port.

Once comfortable, graduate to the **Deep Dive** sections, beginning with [Platform-Neutral Port Architecture](5-platform-neutral-port-architecture) and [The MarkdownConversionPort Contract](7-the-markdownconversionport-contract), which together explain the hexagonal design that everything else builds on.