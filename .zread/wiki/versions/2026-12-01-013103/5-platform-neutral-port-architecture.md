This page explains the central architectural decision behind `zuraffa_html_to_markdown_ffi`: HTML-to-Markdown conversion is exposed as a **platform-neutral port** rather than a concrete FFI call. The port is the seam that lets parser and scraper domain code depend on a stable contract while the native binary, the pure-Dart mock, and the unavailable-host fallback all live behind it. Understanding this seam is the prerequisite for every deeper page in the catalog, because each adapter, model, and failure type is defined *relative to the port*.

## The Port as the Architectural Seam

The package is organized around a single abstract contract, `MarkdownConversionPort`. Its doc comment states the design intent explicitly: it carries **no `dart:ffi` detail**, so a parser or application domain depends on the port, and the native-binary seam lives behind it. This is a textbook **hexagonal (ports-and-adapters)** arrangement — the port is the hexagon boundary, and every concrete backend is an adapter that plugs into it from the outside.

```mermaid
flowchart LR
    subgraph Domain["Domain / Parser / Scraper"]
        C["Consumer code<br/>(example/scraper_consumer.dart)"]
    end

    subgraph Hexagon["Hexagon Boundary"]
        P["MarkdownConversionPort<br/>(abstract contract)"]
    end

    subgraph Adapters["Adapters (implementations)"]
        M["MockMarkdownConversionPort<br/>(pure Dart)"]
        U["UnavailableMarkdownConversionPort<br/>(no backend)"]
        N["Native adapter<br/>(lives outside this repo)"]
    end

    subgraph NativeSeam["Native Seam"]
        NL["NativeLifecycle"]
        NB["NativeBackend"]
        FFI["dart:ffi / bundled binary"]
    end

    C -->|depends on| P
    M -.implements.-> P
    U -.implements.-> P
    N -.implements.-> P
    N --> NL
    NL --> NB
    NB --> FFI
```

The arrows point **inward** toward the port: consumer code depends on the abstraction, and adapters depend on the abstraction too. Nothing in the domain layer imports `dart:ffi`. The library's own barrel file restates this rule as a guarantee: "Native FFI details stay behind the port: parser and application domain contracts depend on `MarkdownConversionPort`, never on `dart:ffi`."

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L1-L10), [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L22-L29)

## The Contract Surface

The port is deliberately small. It exposes exactly two operations, and both are `Future`-returning so that a native call, a mock replay, and an immediate failure all share one asynchronous shape.

| Member | Signature | Responsibility |
|---|---|---|
| `isSupported()` | `Future<bool>` | Reports whether this host can convert at all — a loadable native binary, or a pure-Dart mock. |
| `convert(...)` | `Future<MarkdownConversionResult>` | Converts `html` to Markdown, keyed by an `id`, optionally bounded by `maxInputBytes` and cooperatively aborted by a `CancelToken`. |

The `convert` parameters are the entire cross-cutting contract: `id` identifies the call in results and failure messages; `cancelToken` aborts with a `cancelled` failure; `maxInputBytes` rejects oversized input *before* conversion begins; and a `null` limit lets the port apply its own configured default while a non-null value is honored verbatim. The contract also makes a hard guarantee about errors: `convert` **throws a `MarkdownConversionFailure` on any failure — never a bare exception**. That single rule is what makes every adapter interchangeable from the caller's perspective.

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L17-L43)

## Three Implementations, One Contract

Because the contract is platform-neutral, the package ships two concrete adapters in-tree and anticipates a third (native) adapter that lives outside the repository. All three satisfy the identical surface, which is what allows a consumer to swap backends without changing call shape.

| Implementation | `isSupported()` | Native binary? | Purpose |
|---|---|---|---|
| `MockMarkdownConversionPort` | `true` | No | Deterministic, offline conversion for contract tests and consumer unit tests. |
| `UnavailableMarkdownConversionPort` | `false` | No | Graceful degradation: structured `nativeUnavailable` failure instead of a `dart:ffi` crash. |
| Native adapter (external) | host-dependent | Yes | Production conversion; loads its binary through the lifecycle seam. |

The mock's `isSupported` returns `true` unconditionally because it needs no native library, while the unavailable port returns `false` and converts every `convert` call into a typed `nativeUnavailable` failure. The native adapter is intentionally absent from this repo — the architecture *requires* that the real backend be pluggable, not baked in. The consumer example demonstrates the intended usage: a variable typed as `MarkdownConversionPort` is assigned `MockMarkdownConversionPort()`, and the same variable could hold a native-backed port in production with no other change.

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L23-L48), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L16-L36), [scraper_consumer.dart](example/scraper_consumer.dart#L13-L30)

## Dependency Direction and the Hexagonal Boundary

The migration guide frames the whole package as a replacement of a legacy native dependency in domain code with a typed, mockable port: "domain code depends on `MarkdownConversionPort`, and the native binary lives behind a platform adapter." This is the architectural inversion that defines the page. In the legacy library, domain code called a top-level `convert(html, ...)` that was hard-wired to a native library; in v8, domain code depends on the port and the native library is an implementation detail reachable only through an adapter.

| Legacy (`html_to_markdown_ffi`) | v8 (`zuraffa_html_to_markdown_ffi`) |
|---|---|
| `import 'package:html_to_markdown_ffi/html_to_markdown.dart';` | `import 'package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart';` |
| `convert(html, options:, visitor:)` | `port.convert(id:, html:, maxInputBytes:, cancelToken:)` |
| bare exceptions on failure | typed `MarkdownConversionFailure` |
| native binary loaded eagerly / on demand | lazy, idempotent `NativeLifecycle` |
| real native library required for tests | pure-Dart `MockMarkdownConversionPort` (offline) |

The dependency rule is enforced structurally: the barrel export lists only the port, its request/result/failure models, the mock, the unavailable port, and the lifecycle — there is no export of any `dart:ffi` symbol. A consumer literally cannot reach the FFI layer through the public API; it can only reach the port and its collaborators.

Sources: [migration.md](docs/migration.md#L8-L25), [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L31-L37)

## The Native Lifecycle Seam

The port's neutrality is preserved by a second, smaller seam that the native adapter uses internally: `NativeBackend` and `NativeLifecycle`. `NativeBackend` is a one-method interface (`void load()`) that a platform adapter implements over `dart:ffi` or a bundled binary; the lifecycle owns *when* `load` runs, never *how*. This separation is what keeps construction cheap and Flutter-free: a port adapter must not load its binary at construction, so a host without the binary can still resolve the port and discover `isInitialized` / call `isSupported`.

```mermaid
sequenceDiagram
    participant Consumer
    participant Port as Native adapter (port)
    participant LC as NativeLifecycle
    participant BE as NativeBackend
    participant FFI as dart:ffi / binary

    Consumer->>Port: convert(id, html)
    Port->>LC: initialize()
    alt first call
        LC->>BE: load()
        BE->>FFI: dlopen / bind
        FFI-->>BE: ok
        BE-->>LC: ok
        LC->>LC: _initialized = true
    else already initialized
        LC-->>Port: no-op
    end
    Port-->>Consumer: MarkdownConversionResult
```

The lifecycle is **lazy** (nothing loads at construction), **idempotent** (repeated `initialize` after success is a no-op), and **retrying** (a failed load leaves the lifecycle uninitialized so the next attempt retries, preventing a transient download failure from permanently poisoning the port). The mock and the unavailable port need no lifecycle at all — they have no native backend to load. The full lifecycle contract is documented separately in [Lazy and Idempotent Native Binary Initialization](12-lazy-and-idempotent-native-binary-initialization).

Sources: [native_lifecycle.dart](lib/src/native_lifecycle.dart#L1-L56), [migration.md](docs/migration.md#L73-L79)

## Cross-Cutting Concerns Carried by the Port

The port is not a bare function signature; it is the carrier of three cross-cutting concerns that every adapter must honor uniformly. This uniformity is what makes the adapters substitutable.

| Concern | Carried by | Enforcement point |
|---|---|---|
| **Cancellation** | `CancelToken?` parameter (from `package:zuraffa`) | Each adapter calls `throwIfCancelled()` at safe points and surfaces `MarkdownFailureKind.cancelled`. |
| **Input sizing** | `int? maxInputBytes` parameter + `MarkdownConversionRequest` | Checked against the UTF-8 byte length *before* conversion; overflow yields `MarkdownFailureKind.inputTooLarge`. |
| **Structured failure** | `MarkdownConversionFailure` return/throw type | Every adapter throws only this type, never a bare exception; the `kind` is the machine-readable discriminator. |

The mock demonstrates all three in one `convert` body: it checks the token first, then compares `request.byteLength` against the effective limit, then renders — and it wraps mid-render cancellation into a `cancelled` failure. The unavailable port demonstrates the failure channel in isolation: it skips straight to a `nativeUnavailable` failure. Because both honor the same three concerns, a consumer's `try/catch` on `MarkdownConversionFailure` and its optional `CancelToken` / `maxInputBytes` arguments work identically regardless of which adapter is wired in. Detailed treatment of each concern lives in [The MarkdownConversionPort Contract](7-the-markdownconversionport-contract), [Per-Request Input Sizing and UTF-8 Byte Limits](9-per-request-input-sizing-and-utf-8-byte-limits), and [Cooperative Cancellation with CancelToken](10-cooperative-cancellation-with-canceltoken).

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L94-L130), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L24-L35), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L11-L24)

## The Barrel Export as the Public Surface

The single public library file re-exports the port and its five collaborators, and nothing else. This is the consumer's entire API surface, and it is intentionally free of any FFI symbol. The barrel is what makes the port the *only* thing a downstream package can import.

| Export | Role in the port architecture |
|---|---|
| `markdown_conversion_port.dart` | The abstract contract (the hexagon boundary). |
| `markdown_conversion_request.dart` | Per-call input + size limit. |
| `markdown_conversion_result.dart` | Successful conversion output. |
| `markdown_conversion_failure.dart` | The typed failure channel. |
| `mock_markdown_conversion_port.dart` | Offline adapter. |
| `unavailable_markdown_conversion_port.dart` | Degradation adapter. |
| `native_lifecycle.dart` | The `NativeBackend` / `NativeLifecycle` seam used by native adapters. |

The library doc comment enumerates the guarantees this surface provides — cancellation, size limits, lazy native lifecycle, structured failures, and a pure-Dart mock — and closes with the neutrality rule. A consumer replaces the legacy import with this one import and gains the port without gaining any native coupling.

Sources: [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L1-L37)

## Where to Go Next

The port is the entry point to the architecture; the rest of the catalog expands each seam it defines. To understand how the native FFI layer is kept out of domain contracts, continue to [Decoupling Native FFI from Domain Contracts](6-decoupling-native-ffi-from-domain-contracts). For the precise behavioral guarantees of the contract itself, read [The MarkdownConversionPort Contract](7-the-markdownconversionport-contract), followed by [Conversion Request and Result Models](8-conversion-request-and-result-models). To see how the offline adapter and the degradation adapter keep the port testable and safe, jump to [Deterministic HTML Subset Rendering in the Mock Port](14-deterministic-html-subset-rendering-in-the-mock-port) and [Graceful Degradation via the Unavailable Port](13-graceful-degradation-via-the-unavailable-port). If you are arriving from the legacy library, [Migrating from Legacy html_to_markdown_ffi](4-migrating-from-legacy-html_to_markdown_ffi) shows the before/after call shape that this architecture enables.