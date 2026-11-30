Native binary loading is one of the few operations in a plugin that can fail for reasons entirely outside Dart's control — a missing `.so`/`.dylib`, a failed download, or a corrupt bundle. If a port loaded that binary eagerly in its constructor, merely *resolving* the port could crash a host that never intended to convert anything. This page documents how `NativeLifecycle` and its `NativeBackend` seam make native loading **lazy** (deferred to first use), **idempotent** (loaded exactly once), and **self-healing** (a failed load is retried), while converting every low-level load error into a structured, recoverable failure.

Sources: [native_lifecycle.dart](lib/src/native_lifecycle.dart#L1-L11)

## The Two Roles: Backend Owns *How*, Lifecycle Owns *When*
The design rests on a deliberate separation of concerns expressed as two collaborating types. `NativeBackend` is a single-method seam representing the *mechanism* of loading — a platform adapter implements it over `dart:ffi` and a bundled binary, while the pure-Dart tests implement it as a counter. `NativeLifecycle` wraps a backend and owns the *policy*: when `load()` runs, how often, and what happens when it throws. The lifecycle never knows how the binary is loaded, and the backend never decides when it is loaded. This is what keeps the whole mechanism testable in-process with no native artifact present.

Sources: [native_lifecycle.dart](lib/src/native_lifecycle.dart#L15-L31)

```mermaid
classDiagram
    class NativeBackend {
        <<abstract>>
        +load() void
    }
    class NativeLifecycle {
        -NativeBackend _backend
        -bool _initialized
        +isInitialized bool
        +initialize() Future~void~
    }
    class PlatformAdapter {
        +load() dart:ffi open
    }
    class CountingBackend {
        +loadCount int
        +load() counter
    }
    NativeLifecycle --> NativeBackend : owns (when)
    NativeBackend <|.. PlatformAdapter : how (prod)
    NativeBackend <|.. CountingBackend : how (test)
```

The table below contrasts the two roles so the boundary is unambiguous.

| Concern | Owner | Responsibility | Production impl | Test impl |
|---|---|---|---|---|
| *How* to load | `NativeBackend` | Perform the actual binary load; throw on failure | `dart:ffi` adapter | `CountingBackend` |
| *When* to load | `NativeLifecycle` | Defer, dedupe, retry, translate errors | `NativeLifecycle` | `NativeLifecycle` |

Sources: [native_lifecycle.dart](lib/src/native_lifecycle.dart#L15-L32), [conversion_port_test.dart](test/conversion_port_test.dart#L22-L36)

## Laziness: Nothing Loads at Construction
`NativeLifecycle` stores its backend and a single `bool _initialized` flag defaulting to `false`; the constructor does no I/O. This means constructing a lifecycle — and by extension resolving a port that depends on one — is cheap, Flutter-free, and safe on a host that has no binary at all. A host can construct the port, inspect `NativeLifecycle.isInitialized` (still `false`), and call `MarkdownConversionPort.isSupported` to discover capability *before* any load is attempted. The actual `_backend.load()` runs only inside `initialize()`, on the first genuine need.

Sources: [native_lifecycle.dart](lib/src/native_lifecycle.dart#L27-L46), [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L22-L24)

## Idempotency: The Binary Loads Exactly Once
`initialize()` opens with a guard — `if (_initialized) return;` — so every call after a successful load is a no-op. Only after `load()` returns without throwing does the lifecycle flip `_initialized = true`. The net effect is that repeated `initialize()` calls collapse to a single physical load, which the contract test pins by asserting the backend's `loadCount` stays at `1` across two calls. This idempotency is what makes it safe for multiple callers or repeated conversion attempts to each call `initialize()` without coordinating.

Sources: [native_lifecycle.dart](lib/src/native_lifecycle.dart#L43-L55), [conversion_port_test.dart](test/conversion_port_test.dart#L171-L182)

```mermaid
flowchart TD
    A[initialize called] --> B{_initialized?}
    B -- yes --> C[return: no-op]
    B -- no --> D[_backend.load]
    D -- success --> E[_initialized = true]
    D -- MarkdownConversionFailure --> F[rethrow unchanged]
    D -- other error --> G[throw nativeUnavailable]
    G --> H[_initialized stays false]
    F --> H
    H --> A
```

## Self-Healing Retry After a Failed Load
Because `_initialized` is set *only* on success, a failed load leaves the lifecycle uninitialized. The next `initialize()` therefore re-enters the load path and tries again — a transient failure such as an interrupted download does not permanently poison the port. The retry test drives this precisely: a backend configured to fail its first load throws `nativeUnavailable`, and a second `initialize()` succeeds with `loadCount == 2` and `isInitialized == true`. This "retry, don't latch the failure" behavior is the reason `nativeUnavailable` is modeled as recoverable.

Sources: [native_lifecycle.dart](lib/src/native_lifecycle.dart#L37-L55), [conversion_port_test.dart](test/conversion_port_test.dart#L184-L200)

## Error Translation: Every Load Failure Becomes a Typed Failure
The `try/catch` in `initialize()` enforces the library-wide rule that no bare exception ever escapes. If the backend throws a `MarkdownConversionFailure` already, it is rethrown unchanged (preserving its kind and metadata). Any *other* error is caught and wrapped in `MarkdownConversionFailure.nativeUnavailable`, carrying the original error text in the message. That factory sets `recoverable = true`, signaling to a retry loop that re-running the same call unchanged may succeed — consistent with the self-healing retry above.

Sources: [native_lifecycle.dart](lib/src/native_lifecycle.dart#L45-L54), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L90-L98)

| Backend throws | Lifecycle behavior | Resulting kind | Recoverable |
|---|---|---|---|
| Nothing (success) | Sets `_initialized = true` | — | — |
| `MarkdownConversionFailure` | Rethrown unchanged | Preserved as-is | Preserved |
| Any other error | Wrapped | `nativeUnavailable` | `true` |

Sources: [native_lifecycle.dart](lib/src/native_lifecycle.dart#L45-L55), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L22-L23)

## Relationship to the Port and Graceful Degradation
`NativeLifecycle` is an internal mechanism, not a port itself — it is exported for platform adapters to build on, while domain code depends only on `MarkdownConversionPort`. When no backend can load at all, a host uses `UnavailableMarkdownConversionPort`, whose `isSupported` returns `false` and whose `convert` throws a `nativeUnavailable` failure — the same structured, recoverable outcome the lifecycle produces, but without attempting any load. The pure-Dart mock and the unavailable port need no lifecycle whatsoever, which is why offline contract tests never touch native code.

Sources: [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L31-L37), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L17-L36), [migration.md](docs/migration.md#L73-L79)

```mermaid
flowchart LR
    subgraph Adapters
        L[NativeLifecycle] --> B[NativeBackend]
        U[UnavailableMarkdownConversionPort]
        M[MockMarkdownConversionPort]
    end
    P[MarkdownConversionPort] -. implemented by .-> L
    P -. implemented by .-> U
    P -. implemented by .-> M
    L -->|nativeUnavailable| F[MarkdownConversionFailure]
    U -->|nativeUnavailable| F
```

## Verification Summary
The lifecycle's guarantees are pinned by two focused, native-free tests using a `CountingBackend` double: one asserts lazy + idempotent single-load behavior, the other asserts failed-load retry with a typed `nativeUnavailable` in between. Because these run entirely in-process, the initialization contract is verified without any platform binary.

Sources: [conversion_port_test.dart](test/conversion_port_test.dart#L22-L36), [conversion_port_test.dart](test/conversion_port_test.dart#L171-L201)

## Where to Go Next
- To see the failure this lifecycle emits and how callers branch on it, read [Structured Failures and Recovery Semantics](11-structured-failures-and-recovery-semantics).
- To see the no-backend fallback that mirrors `nativeUnavailable`, read [Graceful Degradation via the Unavailable Port](13-graceful-degradation-via-the-unavailable-port).
- To understand the platform-neutral contract the lifecycle sits behind, read [The MarkdownConversionPort Contract](7-the-markdownconversionport-contract).