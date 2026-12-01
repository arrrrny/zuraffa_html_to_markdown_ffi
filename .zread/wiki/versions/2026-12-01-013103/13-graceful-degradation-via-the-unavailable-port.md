Not every machine that runs a scraper can run the native markdown binary. A developer laptop, a CI container, or a locked-down server may simply not have the compiled library present. If the conversion code assumed the binary was always there, the first call would crash the process deep inside `dart:ffi` — an uncontrolled failure with no useful information. This page explains how the `UnavailableMarkdownConversionPort` turns that situation into a **predictable, typed, recoverable result** instead of a crash, so your application can keep running and decide what to do next. This is a beginner-level explanation: no prior FFI knowledge is required.

Sources: [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L1-L8)

## The Problem: A Missing Backend Must Not Be a Crash

The library's central abstraction is `MarkdownConversionPort`, a platform-neutral contract with two methods: `isSupported()`, which answers "can this host convert at all?", and `convert(...)`, which performs the conversion. Because the contract is platform-neutral, nothing in it mentions `dart:ffi` — the native-binary detail lives behind the port, in a platform adapter. That design is what makes a graceful fallback possible: if a host has no usable backend, you can hand the caller a *different* implementation of the very same contract rather than letting a native call fail.

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L1-L24)

The **Null Object pattern** is the technique at work here. Instead of returning `null` (which callers must remember to check) or throwing an arbitrary error, the library provides a real object that implements the full contract but represents "nothing available." The `UnavailableMarkdownConversionPort` is that object. It is a complete, valid `MarkdownConversionPort`; it just always reports itself unsupported and always fails conversions in a structured way. The class documentation states the intent directly: a consumer on a host without the native binary gets "a structured, recoverable failure instead of a `dart:ffi` crash at call time."

Sources: [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L1-L19)

The following diagram shows the relationship you need before reading the code: one contract, three interchangeable implementations, and the single failure type they all share. Read it left to right — the port sits in the middle, and each concrete port on the right plugs into it.

```mermaid
graph LR
    Consumer["Your scraper code<br/>(depends on the contract only)"]
    Port["MarkdownConversionPort<br/>isSupported() / convert()"]
    Mock["MockMarkdownConversionPort<br/>isSupported → true"]
    Native["Native-backed adapter<br/>(via NativeLifecycle)"]
    Unavail["UnavailableMarkdownConversionPort<br/>isSupported → false"]
    Fail["MarkdownConversionFailure<br/>kind: nativeUnavailable"]

    Consumer --> Port
    Port -.implemented by.-> Mock
    Port -.implemented by.-> Native
    Port -.implemented by.-> Unavail
    Unavail --> Fail
    Native -.can also surface.-> Fail
```

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L17-L43), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L23-L48), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L16-L19)

## Reading the Unavailable Port Line by Line

The entire implementation is short enough to hold in your head, which is deliberate — a fallback should be trivial to audit. The class is `const`-constructible, so creating it costs nothing and requires no configuration, no binary path, and no lifecycle object.

Sources: [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L16-L19)

Its `isSupported()` override is an async function that immediately returns `false`. This is the honest answer for the host: there is no backend, so the host cannot convert. A caller that probes support *before* attempting work can branch on this single boolean and skip conversion entirely, avoiding an exception altogether.

Sources: [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L21-L22)

Its `convert(...)` override accepts exactly the same named parameters as the real contract — `id`, `html`, `maxInputBytes`, and `cancelToken` — but instead of converting, it throws a `MarkdownConversionFailure.nativeUnavailable` carrying a human-readable message and the `id` of the call. Notice that the size limit and cancellation token are accepted and then unused: an unavailable port has nothing to size-check or cancel, so it degrades immediately and consistently rather than partially honoring some parameters.

Sources: [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L24-L35)

## Why the Failure Is Typed and "Recoverable"

The thrown object is not a bare exception. `MarkdownConversionFailure` implements `Exception` and carries four fields a caller can branch on: `kind` (the machine-readable discriminator), `message` (human-readable text), `id` (which call failed), and `recoverable` (whether re-running the same call unchanged could succeed). The `kind` enum names four failure classes, and `nativeUnavailable` is documented as "No native binary is available on this host, or it failed to load."

Sources: [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L11-L47)

The `nativeUnavailable` named constructor sets `recoverable = true` by default. That flag is the key to graceful degradation: it tells a retry loop that the failure is *not* a permanent property of the input. The binary might be installed later, a download might finish, or the host might change — so re-running the identical call is permitted to succeed in the future. Contrast this with `inputTooLarge`, whose constructor hard-codes `recoverable = false`, because re-sending the same oversized bytes will never work.

Sources: [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L70-L98)

| Failure kind | Constructed by | `recoverable` | Meaning for your retry loop |
|---|---|---|---|
| `cancelled` | `MarkdownConversionFailure.cancelled` | `true` | The token was cancelled; re-running with a fresh token may work |
| `inputTooLarge` | `MarkdownConversionFailure.inputTooLarge` | `false` | Send less data; the same bytes will always be rejected |
| `conversion` | `MarkdownConversionFailure.conversion` | `false` | The HTML could not be parsed; log and skip the page |
| `nativeUnavailable` | `MarkdownConversionFailure.nativeUnavailable` | `true` | No backend now; retrying later may succeed |

Sources: [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L60-L98)

## How a Consumer Degrades

Because every failure is typed, your application code degrades by branching on `kind` rather than by guessing from error text. The migration guide shows the canonical shape: wrap the call in a `try`, catch `MarkdownConversionFailure`, and `switch` over the four kinds — skipping on `cancelled`, trimming on `inputTooLarge`, logging and skipping on `conversion`, and degrading on `nativeUnavailable`. The `nativeUnavailable` branch is where an unavailable port lands, and "degrade" can mean anything appropriate to your product: use a cached result, mark the page as unconverted, or fall back to a pure-Dart path.

Sources: [migration.md](docs/migration.md#L51-L71)

The diagram below is the decision flow a consumer follows at runtime. Start at the top: probe support first, and only attempt a conversion if the host is supported; then handle whichever typed failure comes back.

```mermaid
flowchart TD
    A["Call port.isSupported()"] --> B{Supported?}
    B -- "false" --> G["Degrade: skip / cache / fallback"]
    B -- "true" --> C["Call port.convert(...)"]
    C --> D["Success: use result.markdown"]
    C --> E["MarkdownConversionFailure"]
    E --> F{Switch on f.kind}
    F -- "cancelled" --> G
    F -- "inputTooLarge" --> H["Trim / split input"]
    F -- "conversion" --> I["Log + skip page"]
    F -- "nativeUnavailable" --> G
```

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L22-L42), [migration.md](docs/migration.md#L60-L71)

## Choosing the Right Port for Your Environment

The three concrete ports are interchangeable at the contract level but differ in what they need from the host. The table below is the practical decision aid: pick the row that matches your deployment, and your calling code stays identical either way.

| Port | `isSupported()` | Native binary needed? | Best for |
|---|---|---|---|
| `MockMarkdownConversionPort` | `true` | No — pure Dart, no download | Offline tests and local development |
| Native-backed adapter (via `NativeLifecycle`) | depends on load | Yes — loaded lazily on first use | Production scraping on a capable host |
| `UnavailableMarkdownConversionPort` | `false` | No — and never tries | Hosts with no backend; safe fallback |

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L23-L48), [native_lifecycle.dart](lib/src/native_lifecycle.dart#L26-L55), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L16-L35)

A useful detail for beginners: the unavailable port needs **no** `NativeLifecycle`. The lifecycle exists to load a binary lazily and idempotently, retrying a failed load on the next attempt — but the unavailable port has no binary to load, so it skips that machinery entirely. The migration guide states this explicitly: "The pure-Dart mock and `UnavailableMarkdownConversionPort` need no lifecycle at all."

Sources: [migration.md](docs/migration.md#L73-L79), [native_lifecycle.dart](lib/src/native_lifecycle.dart#L1-L11)

## Verifying the Behavior

The contract test suite pins this behavior so it cannot silently regress. The "unavailable native binary" group constructs the port, asserts `isSupported()` is `false`, and then asserts that `convert(...)` throws a `MarkdownConversionFailure` whose `kind` is `nativeUnavailable`. This test runs entirely in-process with no native download, which is the whole point of the graceful-degradation design: the no-backend path is exercised on every machine, including CI.

Sources: [conversion_port_test.dart](test/conversion_port_test.dart#L154-L169)

## Where to Go Next

Now that you understand how a missing backend becomes a typed, recoverable failure, continue with the surrounding failure and lifecycle material: read [Structured Failures and Recovery Semantics](11-structured-failures-and-recovery-semantics) for the full failure taxonomy, then [Lazy and Idempotent Native Binary Initialization](12-lazy-and-idempotent-native-binary-initialization) to see how a *present* binary is loaded safely. To see the opposite of unavailability — a backend that always works offline — move on to [Deterministic HTML Subset Rendering in the Mock Port](14-deterministic-html-subset-rendering-in-the-mock-port).