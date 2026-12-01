Every conversion call in this library terminates in one of two states: a `MarkdownConversionResult` carrying the produced Markdown, or a **typed `MarkdownConversionFailure`** carrying a machine-readable discriminator. There is no third state and no bare exception. This page documents the failure taxonomy itself — the four `MarkdownFailureKind` values, the payload each carries, where each originates in the codebase, and the `recoverable` contract that tells a caller whether re-running the same call unchanged can succeed. It is the reference you branch on when a scrape fails; the mechanics of cancellation, size limiting, and native loading are covered on their own pages and cross-referenced here.

Sources: [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L1-L9), [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L26-L42)

## The One-Exception Rule

The port contract states the guarantee explicitly: `convert` **throws a `MarkdownConversionFailure` on any failure — never a bare exception**. This is a deliberate inversion of the legacy `html_to_markdown_ffi` behavior, where bare exceptions forced callers into brittle `catch`-everything blocks; the migration guide records the swap as `bare exceptions on failure → typed MarkdownConversionFailure (a MarkdownFailureKind)`. The failure object is the entire error surface: a `kind` for branching, a human-readable `message`, the `id` of the call that failed, and a `recoverable` flag for retry logic. Because the `id` is echoed into both the result and the failure, a caller running concurrent scrapes can always correlate a failure back to the exact call that produced it.

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L26-L42), [markdown_conversion_result.dart](lib/src/markdown_conversion_result.dart#L4-L21), [migration.md](docs/migration.md#L20-L23)

## The Failure Taxonomy

`MarkdownFailureKind` is the closed enum a caller switches on. Each value names one **machine-readable class** of failure, and each maps to a distinct producer and a distinct recovery posture:

| Kind | Trigger | Produced by | `recoverable` default | Extra payload |
|------|---------|-------------|----------------------|---------------|
| `cancelled` | The call's `CancelToken` was cancelled | Mock port (and any adapter honoring the token) | `true` | `cancelReason` |
| `inputTooLarge` | Input exceeded the byte limit **before** conversion began | Mock port (size gate) | `false` | `inputBytes`, `limitBytes` |
| `conversion` | HTML could not be parsed or converted | Mock port scenario replay | `false` (overridable) | — |
| `nativeUnavailable` | No native binary on the host, or it failed to load | Unavailable port; `NativeLifecycle.initialize` | `true` | — |

The enum is intentionally small and closed: four kinds cover the entire failure surface of a scraper conversion, so a caller's `switch` is exhaustive and the compiler enforces it. Note the asymmetry in the defaults — **cancellation and native-unavailability are recoverable; oversized input and conversion errors are not** — which is the taxonomy's core design decision.

Sources: [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L11-L24), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L21-L35), [native_lifecycle.dart](lib/src/native_lifecycle.dart#L43-L55)

## Anatomy of a Failure

The class is a plain immutable value object implementing `Exception`. Beyond the three universal fields (`kind`, `message`, `id`), it carries **kind-specific payload fields** that are `null` for the kinds they do not describe: `cancelReason` for `cancelled`, and `inputBytes` / `limitBytes` for `inputTooLarge`. This keeps one failure type covering all four kinds without a per-kind class hierarchy — the payload you need is present exactly when the kind makes it meaningful.

The recoverability default is pinned per constructor, not left to the caller. The general constructor defaults `recoverable` to `false` (fail-safe: assume a retry is pointless unless proven otherwise), while each named constructor pins the semantically correct value:

| Constructor | `recoverable` | Rationale |
|-------------|---------------|-----------|
| `MarkdownConversionFailure(...)` (general) | `false` | Fail-safe default |
| `.cancelled(...)` | `true` | Re-issuing without cancellation can succeed |
| `.inputTooLarge(...)` | `false` | Same input will always exceed the same limit |
| `.conversion(...)` | `false` (parameter overridable) | Malformed input is normally deterministic |
| `.nativeUnavailable(...)` | `true` | A transient download/load failure may resolve |

Sources: [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L26-L58), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L60-L98)

## Where Failures Originate

Three components in the library produce failures, and the producer is a reliable predictor of the kind. The diagram below shows the mapping; the prerequisite is simply the taxonomy table above — each edge is a concrete `throw` site in the source.

```mermaid
flowchart LR
    subgraph Producers
        M["MockMarkdownConversionPort"]
        U["UnavailableMarkdownConversionPort"]
        L["NativeLifecycle.initialize"]
    end

    M -->|"cancelToken cancelled"| C["cancelled<br/>(recoverable)"]
    M -->|"byteLength > limit"| I["inputTooLarge<br/>(not recoverable)"]
    M -->|"failing / corruptBoundary /<br/>crashAfter scenario"| V["conversion<br/>(not recoverable)"]
    U -->|"always"| N["nativeUnavailable<br/>(recoverable)"]
    L -->|"backend.load() throws<br/>a non-typed error"| N
    L -->|"backend already threw<br/>a typed failure"| R["rethrow unchanged"]
```

The mock port is the richest producer: it checks the token before and during conversion (translating zuraffa's `CancelledException` into a typed `cancelled` failure), gates on byte length before any rendering, and replays scripted `conversion` failures through its scenario policy. The unavailable port collapses every call into a single `nativeUnavailable` failure. The lifecycle is the **normalizing boundary**: it rethrows an already-typed `MarkdownConversionFailure` untouched, but wraps *any* other error from the backend's `load()` into a `nativeUnavailable` failure — so even a raw `StateError` from deep inside `dart:ffi` reaches the caller as taxonomy, not as a crash.

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L50-L77), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L94-L130), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L24-L35), [native_lifecycle.dart](lib/src/native_lifecycle.dart#L20-L24), [native_lifecycle.dart](lib/src/native_lifecycle.dart#L43-L55)

## Recovery Semantics: Branching on `recoverable`

The `recoverable` flag answers exactly one question: **can re-running the same call, unchanged, succeed?** It is the contract a retry loop keys on — `true` means a transient condition (a cancelled token that will not be cancelled next time, a native binary that may finish downloading), `false` means the failure is deterministic given the same inputs (the same bytes will always exceed the same limit; the same malformed HTML will always fail to convert). The recovery *action* per kind is a caller decision, but the library's own semantics suggest a default for each:

| Kind | `recoverable` | Suggested recovery |
|------|---------------|--------------------|
| `cancelled` | `true` | Skip the page, or re-issue the call with a fresh token |
| `inputTooLarge` | `false` | Trim or split the HTML, or raise `maxInputBytes`; never blind-retry |
| `conversion` | `false` | Log and skip the page — the input itself is the problem |
| `nativeUnavailable` | `true` | Retry later (the lifecycle retries the load on the next `initialize`), or degrade |

A minimal consumer that honors the contract looks like this — the same shape the migration guide recommends:

```dart
try {
  final r = await port.convert(id: 'p', html: html);
} on MarkdownConversionFailure catch (f) {
  if (!f.recoverable) {
    // Deterministic: change the input or the limit, don't retry blindly.
    log('skip ${f.id}: ${f.kind} — $f.message');
    return;
  }
  // Recoverable: a later attempt may succeed (fresh token, loaded binary).
  retryQueue.add(f.id);
}
```

The contract tests pin each recovery-relevant behavior: a cancelled token (pre-cancelled and cancelled mid-flight) surfaces `cancelled`; oversized input surfaces `inputTooLarge` *before* conversion; the unavailable port surfaces `nativeUnavailable` rather than crashing; and a failed native load surfaces `nativeUnavailable` but is **retried on the next `initialize` call**, which then succeeds — the lifecycle leaves itself uninitialized after a failed load precisely so recovery is possible.

Sources: [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L37-L38), [migration.md](docs/migration.md#L51-L70), [conversion_port_test.dart](test/conversion_port_test.dart#L75-L128), [conversion_port_test.dart](test/conversion_port_test.dart#L154-L200)

## Malformed Input Is Not Automatically a Failure

One subtlety of the taxonomy: **malformed HTML and failed conversion are different things**. The boundary fixtures — an unclosed-tag document, an empty/whitespace document, and a deeply nested one — all convert *without crashing*, producing some Markdown (possibly an empty string) rather than an exception. A genuine `conversion` failure is not "the HTML looks wrong"; it is "the backend could not produce output," which the mock models explicitly through its corrupt-boundary and failing scenarios. The practical consequence for recovery logic: do not treat empty output as a failure signal, and do not expect malformed-but-parseable pages to throw — reserve the `conversion` branch for real backend rejections.

Sources: [boundary_fixtures_test.dart](test/boundary_fixtures_test.dart#L1-L8), [boundary_fixtures_test.dart](test/boundary_fixtures_test.dart#L17-L52), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L61-L69)

## Where to Go Next

The failure taxonomy is the vocabulary the rest of the lifecycle pages use. To see the recovery mechanism behind `nativeUnavailable` in full — lazy loading, idempotence, and retry-on-next-attempt — continue to [Lazy and Idempotent Native Binary Initialization](12-lazy-and-idempotent-native-binary-initialization), then to [Graceful Degradation via the Unavailable Port](13-graceful-degradation-via-the-unavailable-port) for the always-recoverable degradation path. For the two input-side kinds, the mechanics live in [Cooperative Cancellation with CancelToken](10-cooperative-cancellation-with-canceltoken) and [Per-Request Input Sizing and UTF-8 Byte Limits](9-per-request-input-sizing-and-utf-8-byte-limits). Finally, [Scenario Replay with MockScenarioPolicy](15-scenario-replay-with-mockscenariopolicy) and [Contract Tests and Malformed Input Boundary Fixtures](16-contract-tests-and-malformed-input-boundary-fixtures) show how every branch of this taxonomy is exercised offline.