`MarkdownConversionPort` is the central abstract contract of `zuraffa_html_to_markdown_ffi`. It defines a clean, platform-neutral boundary that allows scraper engines, parsers, and application code to convert HTML into Markdown without ever touching low-level `dart:ffi` bindings, dynamic library loading, or backend-specific error codes. Whether you are writing offline unit tests, running a local scraper example, or wiring a native platform adapter, your code interacts with this single, predictable interface.

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L1-L10), [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L1-L29)

## Why a Port Contract Matters to Beginners

In traditional FFI packages, application code calls a top-level function that directly loads a native binary and throws raw platform exceptions when things go wrong. That tightly couples your business logic to the operating system and makes unit testing impossible without downloading native binaries. The **hexagonal (ports-and-adapters) architecture** solves this by defining `MarkdownConversionPort` as an abstract base class (`abstract class MarkdownConversionPort`) that specifies *what* a conversion operation does—not *how* it loads or executes native code.

Because `MarkdownConversionPort` contains zero `dart:ffi` imports and depends only on pure Dart types plus `CancelToken` from `package:zuraffa/zuraffa.dart`, any class that extends `MarkdownConversionPort` automatically plugs into your application. This allows you to swap between a deterministic offline mock during development and a real native backend in production without changing a single line of consumer logic.

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L1-L16), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L1-L15)

The diagram below illustrates how `MarkdownConversionPort` sits at the center of the architecture, decoupling consumer code from concrete implementations:

```mermaid
graph TD
    Consumer["Scraper / Parser Domain Code"] -->|depends only on| Port["MarkdownConversionPort (Abstract Contract)"]
    Port -.->|implemented by| Mock["MockMarkdownConversionPort (Pure-Dart Offline)"]
    Port -.->|implemented by| Unavailable["UnavailableMarkdownConversionPort (Host Fallback)"]
    Port -.->|implemented by| NativeAdapter["Custom Native Platform Adapter"]
    NativeAdapter -->|uses| Lifecycle["NativeLifecycle & NativeBackend (dart:ffi seam)"]
```

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L17-L43), [native_lifecycle.dart](lib/src/native_lifecycle.dart#L15-L29), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L23-L34)

## Anatomy of the Contract

At its core, `MarkdownConversionPort` exposes a constant constructor and two asynchronous methods: `isSupported()` and `convert(...)`. Together, they let a caller check host availability upfront and execute a conversion with explicit correlation, resource sizing, and cooperative cancellation controls.

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L17-L43)

| Member | Signature | Purpose & Beginner Notes |
| :--- | :--- | :--- |
| **Constructor** | `const MarkdownConversionPort()` | Provides a constant default constructor so subclasses (such as `UnavailableMarkdownConversionPort`) can be instantiated as `const` values. |
| **`isSupported`** | `Future<bool> isSupported()` | Returns `true` if the backend can run conversions on the current host (or if it is a pure-Dart mock), and `false` when no native binary is loadable. |
| **`convert`** | `Future<MarkdownConversionResult> convert({required String id, required String html, int? maxInputBytes, CancelToken? cancelToken})` | Converts `html` into a `MarkdownConversionResult`. Guarantees that any failure is thrown as a typed `MarkdownConversionFailure`—never a bare exception. |

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L18-L43)

### Parameters of `convert(...)`

Every call to `convert` requires two named arguments (`id` and `html`) and accepts two optional named arguments (`maxInputBytes` and `cancelToken`). Understanding how each parameter behaves is the key to using the contract safely:

- **`id` (`required String`)**: A correlation identifier chosen by the caller (for example, `'scrape-1'` or a URL hash). The port attaches this exact `id` to both successful `MarkdownConversionResult` objects and thrown `MarkdownConversionFailure` objects, making it easy to trace which page or task succeeded or failed in concurrent scraper queues.
- **`html` (`required String`)**: The raw HTML string to be converted into Markdown.
- **`maxInputBytes` (`int?`)**: An optional per-request UTF-8 byte limit checked *before* conversion begins. When omitted (`null`), the port falls back to its own configured default limit (such as `MarkdownConversionRequest.defaultMaxInputBytes`, which is 10 MiB). When provided as a non-null integer, that exact limit is honored verbatim.
- **`cancelToken` (`CancelToken?`)**: An optional cancellation handle from `package:zuraffa/zuraffa.dart`. If the token is cancelled before or during conversion, the port stops work and throws a `MarkdownConversionFailure` with kind `MarkdownFailureKind.cancelled`.

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L26-L42), [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L11-L33), [markdown_conversion_result.dart](lib/src/markdown_conversion_result.dart#L4-L21)

## Control Flow Inside a Compliant Implementation

To help beginners understand what happens when `convert(...)` is invoked, the diagram below traces the execution path defined by the contract and demonstrated in the reference implementations:

```mermaid
flowchart TD
    Start([Caller invokes port.convert]) --> CheckCancel["Check cancelToken.throwIfCancelled()"]
    CheckCancel -->|Cancelled| FailCancel["Throw MarkdownConversionFailure.cancelled"]
    CheckCancel -->|Active| CheckSize{"UTF-8 byteLength > effectiveLimit?"}
    CheckSize -->|Yes| FailSize["Throw MarkdownConversionFailure.inputTooLarge"]
    CheckSize -->|No| CheckSupport{"Backend available & parses cleanly?"}
    CheckSupport -->|No / Malformed HTML| FailConv["Throw MarkdownConversionFailure.conversion or .nativeUnavailable"]
    CheckSupport -->|Yes| Success([Return MarkdownConversionResult with markdown, id])
```

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L94-L130), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L21-L36), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L11-L24)

Notice that no matter which path is taken, the caller never receives an untyped Dart `Exception`. Every failure mode is normalized into a structured `MarkdownConversionFailure` carrying a `MarkdownFailureKind`, a human-readable `message`, the originating `id`, and a `recoverable` flag indicating whether retrying the identical call unchanged could succeed.

Sources: [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L26-L58), [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L15-L21)

## Using the Contract in Your Code

Whether you are migrating from the legacy `html_to_markdown_ffi` package or starting fresh, consuming `MarkdownConversionPort` follows a simple, uniform pattern: declare the variable as `MarkdownConversionPort`, call `convert(...)`, and catch `MarkdownConversionFailure` to branch on `f.kind`.

```dart
import 'package:zuraffa/zuraffa.dart';
import 'package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart';

Future<void> scrapePage(MarkdownConversionPort port, String html) async {
  // 1. Optionally check if the host supports conversion
  if (!await port.isSupported()) {
    return;
  }

  // 2. Convert with correlation ID, size limit, and cancellation support
  final token = CancelToken();
  try {
    final result = await port.convert(
      id: 'page-42',
      html: html,
      maxInputBytes: 1024 * 1024, // 1 MiB limit for this call
      cancelToken: token,
    );
    print(result.markdown);
  } on MarkdownConversionFailure catch (f) {
    // 3. Branch cleanly on the typed failure kind
    switch (f.kind) {
      case MarkdownFailureKind.cancelled:
        // Handle user or timeout cancellation
        break;
      case MarkdownFailureKind.inputTooLarge:
        // Inspect f.inputBytes and f.limitBytes
        break;
      case MarkdownFailureKind.conversion:
        // Log malformed HTML and skip page
        break;
      case MarkdownFailureKind.nativeUnavailable:
        // Fall back gracefully when binary is missing
        break;
    }
  }
}
```

Sources: [scraper_consumer.dart](example/scraper_consumer.dart#L13-L34), [conversion_port_test.dart](test/conversion_port_test.dart#L38-L73), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L60-L103)

## Implementing `MarkdownConversionPort`

When building a custom backend or test double, you simply `extend MarkdownConversionPort` and override `isSupported()` and `convert(...)`. The table below compares the three built-in ways the contract is utilized in this package so you can choose the right approach for your task:

| Implementation Pattern | Class / Mechanism | When to Use It | Key Contract Behavior |
| :--- | :--- | :--- | :--- |
| **Offline Development & Testing** | `MockMarkdownConversionPort` | Running unit tests, CI pipelines, or local examples without downloading native binaries. | Always returns `true` from `isSupported()` and converts a deterministic HTML subset in pure Dart. |
| **Host Capability Fallback** | `UnavailableMarkdownConversionPort` | Providing a safe fallback instance on platforms where the native binary is not present. | Returns `false` from `isSupported()` and throws `MarkdownConversionFailure.nativeUnavailable` (with `recoverable: true`). |
| **Production Native Adapter** | `class MyPort extends MarkdownConversionPort` + `NativeLifecycle` | Connecting the scraper engine to the real native FFI library on target hosts. | Loads the binary lazily and idempotently via `NativeLifecycle.initialize()`, keeping `dart:ffi` out of the domain layer. |

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L23-L48), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L16-L36), [native_lifecycle.dart](lib/src/native_lifecycle.dart#L26-L56)

## Next Steps in the Catalog

Now that you understand the `MarkdownConversionPort` contract and its two core methods, continue through the **Deep Dive** catalog to explore the supporting models, execution controls, and lifecycle mechanics:

- **Explore the Architectural Foundations**:
  - [Platform-Neutral Port Architecture](5-platform-neutral-port-architecture)
  - [Decoupling Native FFI from Domain Contracts](6-decoupling-native-ffi-from-domain-contracts)
- **Master Request Inputs, Results, and Execution Controls**:
  - [Conversion Request and Result Models](8-conversion-request-and-result-models)
  - [Per-Request Input Sizing and UTF-8 Byte Limits](9-per-request-input-sizing-and-utf-8-byte-limits)
  - [Cooperative Cancellation with CancelToken](10-cooperative-cancellation-with-canceltoken)
- **Understand Failures, Lifecycle, and Graceful Degradation**:
  - [Structured Failures and Recovery Semantics](11-structured-failures-and-recovery-semantics)
  - [Lazy and Idempotent Native Binary Initialization](12-lazy-and-idempotent-native-binary-initialization)
  - [Graceful Degradation via the Unavailable Port](13-graceful-degradation-via-the-unavailable-port)
- **Verify Behavior Offline with Mocks and Contract Tests**:
  - [Deterministic HTML Subset Rendering in the Mock Port](14-deterministic-html-subset-rendering-in-the-mock-port)
  - [Scenario Replay with MockScenarioPolicy](15-scenario-replay-with-mockscenariopolicy)
  - [Contract Tests and Malformed Input Boundary Fixtures](16-contract-tests-and-malformed-input-boundary-fixtures)