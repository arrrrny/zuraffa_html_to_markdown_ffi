This page examines the mechanism by which `zuraffa_html_to_markdown_ffi` keeps `dart:ffi` out of the code that a scraper or parser actually depends on. Where [Platform-Neutral Port Architecture](5-platform-neutral-port-architecture) introduced the hexagonal arrangement and the shape of the contract, this page goes one level down into the *seam itself*: which types form the boundary, how a native-layer error is prevented from escaping as a foreign exception, how the boundary is enforced structurally rather than by convention alone, and what the arrangement costs. The scope is deliberately narrow — the contract's per-call parameters, the failure taxonomy, and the lifecycle's timing semantics are covered on their own pages and are referenced here only where they bear on the decoupling.

## Two Tiers, One Direction of Dependency

The decoupling is not a single abstraction but a pair of them, stacked. **Tier 1** is the domain-facing contract, `MarkdownConversionPort`, together with its request, result, and failure models. **Tier 2** is the native-facing pair, `NativeBackend` and `NativeLifecycle`, which exist solely so that a platform adapter has somewhere to put the FFI code. The tiers are separated by a rule stated in the library's own documentation: native FFI details stay behind the port, so parser and application domain contracts depend on `MarkdownConversionPort` and never on `dart:ffi`.

Before reading the diagram, one prerequisite: the arrows below distinguish *implements* (dashed, pointing at the contract) from *depends on* (solid, pointing inward). The platform adapter is drawn outside the repository boundary because the decoupling is precisely what allows it to live there — this package ships no FFI code at all.

```mermaid
flowchart TB
    subgraph T1["Tier 1 — domain-facing, no FFI vocabulary"]
        PORT["MarkdownConversionPort<br/>isSupported() / convert()"]
        REQ["MarkdownConversionRequest"]
        RES["MarkdownConversionResult"]
        FAIL["MarkdownConversionFailure"]
    end

    subgraph T2["Tier 2 — native-facing, FFI named once"]
        LC["NativeLifecycle<br/>owns WHEN load runs"]
        NB["NativeBackend<br/>load() — owns HOW"]
    end

    subgraph OUT["Outside this repository"]
        ADP["Platform adapter"]
        FFI["dart:ffi / bundled binary"]
    end

    CONSUMER["Parser / scraper domain code"] -->|depends on| PORT
    PORT --> REQ
    PORT --> RES
    PORT --> FAIL
    ADP -.implements.-> PORT
    ADP --> LC
    LC --> NB
    NB --> FFI
    LC -->|throws typed failure| FAIL
```

The dependency arrows all point toward Tier 1. Nothing in the domain layer imports Tier 2, and Tier 2 is the only place where the FFI is even named — and it is named in a doc comment, not in code.

Sources: [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L22-L29), [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L1-L10), [native_lifecycle.dart](lib/src/native_lifecycle.dart#L15-L24)

## Tier 1: A Contract With No FFI Vocabulary

The port file is the cleanest evidence of the boundary because of what it *imports*. Its entire import list is `package:zuraffa/zuraffa.dart` — the source of `CancelToken` — plus two sibling model files, the failure type and the result type. There is no `dart:ffi`, no `dart:io`, no platform channel, and no conditional import. The one time the port's documentation mentions `dart:ffi`, it does so to prohibit it: the contract "carries no `dart:ffi` detail," and the native-binary seam lives behind it.

This matters more than it first appears. Because the contract's transitive dependency set contains nothing platform-specific, a consumer that depends on the port inherits no platform constraint whatsoever — which is why the package can describe itself as Flutter-free and usable from a CLI, a server, or a worker. The neutrality is a property of the import graph, not merely of the documentation.

| Tier 1 type | Role at the boundary | Platform-specific imports |
|---|---|---|
| `MarkdownConversionPort` | The contract every adapter and the mock implement. | None (`zuraffa` + two model files only) |
| `MarkdownConversionRequest` | Per-call `html` plus the `maxInputBytes` limit. | None (`dart:convert` only, for UTF-8 byte length) |
| `MarkdownConversionResult` | Successful output: `markdown`, optional `metadata`, `id`. | None |
| `MarkdownConversionFailure` | The single failure channel, discriminated by `MarkdownFailureKind`. | None |

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L12-L15), [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L9-L9), [markdown_conversion_result.dart](lib/src/markdown_conversion_result.dart#L1-L21), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L11-L24)

## Tier 2: The `NativeBackend` Seam

Tier 2 exists to answer a question the port must not answer: *how does the binary get loaded?* The answer is a one-method abstract interface, `NativeBackend`, whose single member is `void load()`. Its documentation is explicit about the division of labour — a platform adapter implements it over `dart:ffi` or a bundled binary, while the pure-Dart tests implement it as a counter, and "the lifecycle owns *when* `load` runs, never *how*."

Two properties of that signature are load-bearing for the decoupling. First, `load()` returns `void` and takes no arguments, so the interface carries no native types — no `Pointer`, no `DynamicLibrary`, no struct — which means the seam can be implemented in pure Dart without any FFI import. Second, `load()` is synchronous while `NativeLifecycle.initialize()` is `async`; the asynchrony lives in the lifecycle, not in the backend contract, so a backend is free to bind a library synchronously without the contract promising a Future it cannot honor.

| Type | Owns | Does not own |
|---|---|---|
| `NativeBackend` | *How* the binary is obtained; throws on failure. | When loading happens; retry policy; error typing. |
| `NativeLifecycle` | *When* loading happens; idempotency; retry after failure; error translation. | Any knowledge of `dart:ffi`, dlopen, or the binary's location. |
| Platform adapter (external) | Implementing `MarkdownConversionPort`; wiring a `NativeBackend` into a `NativeLifecycle`. | The contract's shape; the failure taxonomy. |

Sources: [native_lifecycle.dart](lib/src/native_lifecycle.dart#L15-L35), [migration.md](docs/migration.md#L73-L79)

## The Error Translation Boundary

A seam is only as good as its handling of the failure case, and this is where the decoupling is most consequential. A native load can fail in ways the domain layer has no vocabulary for — a missing symbol, a `StateError` from a test double, an `OSError` from the platform. If any of those propagated, the port's guarantee that every failure is a typed `MarkdownConversionFailure` would be broken at exactly the moment the host is most degraded. `initialize()` therefore wraps the `load()` call in a two-arm catch: an already-typed `MarkdownConversionFailure` is rethrown unchanged, and *anything else* is converted into `MarkdownConversionFailure.nativeUnavailable` with the original error interpolated into the message.

```mermaid
flowchart LR
    A["initialize() called"] --> B{"_initialized?"}
    B -->|yes| Z["return — no-op"]
    B -->|no| C["_backend.load()"]
    C -->|throws MarkdownConversionFailure| D["rethrow unchanged"]
    C -->|throws any other error| E["wrap: nativeUnavailable<br/>'...failed to load: $error'"]
    C -->|returns normally| F["_initialized = true"]
    D --> G["caller sees only<br/>MarkdownConversionFailure"]
    E --> G
```

The `nativeUnavailable` kind is defined as **recoverable**, which is the semantic payoff of the translation: a caller's retry loop can distinguish "this host cannot convert right now" from "this input is malformed," and branch accordingly. Note the deliberate asymmetry — a failure raised by a dependency that is *already* typed passes through untouched, so an adapter that wants to signal something more specific than "unavailable" can do so without fighting the wrapper.

One honest limitation follows from the same code: the original exception object is not retained as a chained cause, only stringified into `message`. Diagnosing a native load failure therefore depends on the text of the message rather than on a structured cause, which is a reasonable trade for a Flutter-free contract package but worth knowing when you write a platform adapter.

Sources: [native_lifecycle.dart](lib/src/native_lifecycle.dart#L43-L55), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L22-L23), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L90-L98)

## How the Boundary Is Enforced Structurally

Documentation alone would leave the boundary as a convention. Three structural facts make it difficult to violate by accident.

| Enforcement mechanism | Where it lives | What it prevents |
|---|---|---|
| The barrel export list | `zuraffa_html_to_markdown_ffi.dart` re-exports exactly seven files: the port, request, result, failure, mock, unavailable port, and lifecycle. | A consumer reaching any FFI symbol — there is none to reach. |
| The import graph of `lib/` | An audit of every `import` directive in `lib/` shows no `dart:ffi`; the token appears only inside doc comments that forbid it. | The FFI layer being pulled in transitively through the contract. |
| The dependency set | `pubspec.yaml` declares a single runtime dependency, `zuraffa`, and states the package stays Flutter-free. | A platform SDK or prebuilt-binary fetch becoming a precondition for depending on the port. |

The consequence is that the decoupling is *load-bearing* rather than aspirational: the native adapter is not merely permitted to live in another repository, it is required to, because this package contains no code that could load a binary. The `UnavailableMarkdownConversionPort` is the in-tree proof of the other direction — a host with no backend still resolves a valid port, reports `isSupported()` as `false`, and receives a structured `nativeUnavailable` failure instead of a `dart:ffi` crash at call time.

Sources: [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L31-L37), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L1-L8), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L21-L35), [pubspec.yaml](pubspec.yaml#L24-L29)

## The Seam Proves Itself by Being Substitutable

The strongest evidence that a boundary is real is that the code behind it can be swapped for a fake without touching anything in front of it. The contract test suite does exactly that: `CountingBackend implements NativeBackend`, increments a counter on each `load()`, and optionally throws a `StateError` on the first attempt. No `dart:ffi`, no binary, no download — and the lifecycle tests still pin the real behaviors, asserting that construction loads nothing, that repeated `initialize()` calls leave `loadCount` at `1`, and that a failed first load is retried so the second attempt succeeds and `isInitialized` becomes `true`.

| | Production platform adapter | `CountingBackend` (test double) |
|---|---|---|
| Implements | `NativeBackend` over `dart:ffi` or a bundled binary | `NativeBackend` in pure Dart |
| Effect of `load()` | Binds the real native library | `loadCount++`; throws once when `failFirst` is set |
| Failure injected | Platform / dlopen error | `StateError('simulated load failure')` |
| Needs a binary present | Yes | No |
| Exercises the same lifecycle code | Yes | Yes |

Because the double satisfies the same one-method interface, the lifecycle's laziness, idempotency, retry, and error translation are all verified without the native layer existing. That is the decoupling paying a dividend: the boundary is not just a design statement, it is a test seam.

Sources: [conversion_port_test.dart](test/conversion_port_test.dart#L22-L36), [conversion_port_test.dart](test/conversion_port_test.dart#L171-L201), [native_lifecycle.dart](lib/src/native_lifecycle.dart#L26-L55)

## What the Decoupling Buys, and What It Costs

| What it buys | What it costs |
|---|---|
| Domain code depends on a contract with no platform imports, so the package is usable from CLI, server, worker, or Flutter. | One extra indirection: an adapter must construct a `NativeBackend` and a `NativeLifecycle` instead of calling a top-level `convert(html)` function. |
| The whole contract suite runs offline against the mock and the counting double — no binary, no download. | The contract cannot enforce its own cross-cutting rules; each adapter must honor cancellation and `maxInputBytes` itself, as the mock does explicitly. |
| Native failures are translated into a typed, recoverable `nativeUnavailable` instead of escaping as a foreign exception. | The translation is lossy — the originating exception survives only as interpolated message text, not as a chained cause. |
| A host with no backend degrades gracefully through `UnavailableMarkdownConversionPort`. | Idempotency is per `NativeLifecycle` instance, not process-wide, so two adapters in one process each load once. |
| The native adapter can live outside this repository, and the mock plus unavailable port need no lifecycle at all. | Verifying that a real adapter honors the contract requires native tests that are reported separately from the offline suite. |

The trade is favourable for this package's stated purpose, which is to replace a native dependency *inside domain code* with a typed port. The costs are all localized to the adapter author, while the benefits accrue to every consumer.

Sources: [migration.md](docs/migration.md#L8-L25), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L99-L118), [native_lifecycle.dart](lib/src/native_lifecycle.dart#L27-L32), [migration.md](docs/migration.md#L81-L89)

## Where to Go Next

The boundary described here is the reason the rest of the catalog can treat the port as a stable contract. For the precise behavior of the two operations every adapter must implement, continue to [The MarkdownConversionPort Contract](7-the-markdownconversionport-contract). For the timing and retry semantics of the Tier 2 seam in depth — laziness, idempotency, and the failed-load retry — read [Lazy and Idempotent Native Binary Initialization](12-lazy-and-idempotent-native-binary-initialization). To see the no-backend branch of the decoupling from the consumer's side, continue to [Graceful Degradation via the Unavailable Port](13-graceful-degradation-via-the-unavailable-port), and for the semantics of the failure type that carries `nativeUnavailable`, see [Structured Failures and Recovery Semantics](11-structured-failures-and-recovery-semantics). If you want to confirm that the offline suite really exercises this seam without a binary, the fixtures and contract tests are catalogued in [Contract Tests and Malformed Input Boundary Fixtures](16-contract-tests-and-malformed-input-boundary-fixtures). For the wider hexagonal picture that this page narrows, return to [Platform-Neutral Port Architecture](5-platform-neutral-port-architecture).