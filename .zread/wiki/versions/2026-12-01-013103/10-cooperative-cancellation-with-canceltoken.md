Every conversion in this library can be interrupted, but only because the conversion itself agrees to look for the interruption. Cancellation here is **cooperative**: a caller holds a `CancelToken`, flips it, and the port discovers the flip at a series of explicit checkpoints and aborts with a typed failure. Nothing is killed, no isolate is torn down, and no partially rendered Markdown escapes. This page documents where the token enters the contract, exactly where the port inspects it, how a detected cancellation becomes a structured `MarkdownConversionFailure`, and what the offline tests pin down about responsiveness.

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L1-L10), [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L8-L10)

## Why Cooperative Rather Than Preemptive

A conversion is a loop over characters and tags. Preemptive interruption would require the port to own the thread or isolate running the work, which would drag `dart:ffi` and platform scheduling into a contract that is deliberately platform-neutral. The chosen design inverts the responsibility: the port exposes **poll points**, and the token carries the state that those poll points read. The consequence is a guarantee that is easy to state and easy to test — a cancelled conversion stops at the next checkpoint, and never returns a result.

The token type itself is not defined in this package. It arrives from the Zuraffa v8 primitives dependency, which the package pins at `8.0.0-dev.1` precisely so that cancellation, the failure taxonomy, and the mock scenario policies share one vocabulary across Zuraffa packages.

Sources: [pubspec.yaml](pubspec.yaml#L24-L29), [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L12-L15)

```mermaid
flowchart LR
    subgraph "Caller side"
      T["CancelToken<br/>(held by the scraper)"]
      T -- "cancel(reason)" --> F["token.isCancelled = true<br/>token.cancelReason = reason"]
    end
    subgraph "Port side"
      P1["checkpoint 1<br/>throwIfCancelled()"]
      P2["checkpoint 2..n<br/>render loop"]
      P3["checkpoint n+1<br/>chunked write"]
    end
    F -. "read at next checkpoint" .-> P1
    P1 --> P2 --> P3
    P2 -. "polls between tags" .-> F
    P3 -. "polls every 16 chars" .-> F
```

## The Token as an Opt-In Named Parameter

`cancelToken` is the last named parameter of `convert`, and it is nullable with no default beyond `null`. That shape encodes a policy: a caller that does not care about interruption passes nothing and the port runs to completion, while a scraper that wants a bound on a slow page passes a token and gains the ability to abort. The same parameter appears on every implementation of the port, so the capability is uniform across the mock, a production platform adapter, and the degraded no-backend port.

| Parameter | Type | Role in cancellation |
| --- | --- | --- |
| `id` | `String` (required) | Correlates the resulting `cancelled` failure with the call that was aborted. |
| `html` | `String` (required) | The input being converted when the cancellation is observed. |
| `maxInputBytes` | `int?` | Independent execution control, evaluated *after* the first cancellation check. |
| `cancelToken` | `CancelToken?` | The cooperative interruption handle; `null` disables cancellation entirely. |

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L26-L42), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L50-L56), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L24-L30)

## Three Checkpoint Classes in the Conversion Pipeline

The mock is the reference implementation of the cancellation protocol, and it checks the token at three distinct granularities. The first check is a **pre-flight gate** at the very top of the conversion body, before the size budget is even computed, so a token cancelled before the call is rejected without any work. The second sits at the **head of the render loop**, once per source position, so a large document is polled once per tag or text run. The third is inside the **chunked writer**, which flushes text in 16-character slices and polls before and after each optional delay, so even one enormous text node remains interruptible.

```mermaid
flowchart TD
    A["convert(id, html, cancelToken)"] --> B{"checkpoint 1<br/>throwIfCancelled"}
    B -- "throws CancelledException" --> X["MarkdownConversionFailure.cancelled"]
    B -- "passes" --> C["resolve effectiveLimit<br/>check byteLength"]
    C --> D["_render(html, cancelToken)"]
    D --> E{"checkpoint 2<br/>loop head, per position"}
    E -- "throws" --> X
    E -- "passes" --> F["text run → _writeChunked"]
    F --> G{"checkpoint 3<br/>per 16-char chunk<br/>+ after chunkDelay"}
    G -- "throws" --> X
    G -- "passes" --> H["write chunk"]
    H --> F
    F --> E
    E --> I["return MarkdownConversionResult"]
```

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L94-L107), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L132-L149), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L164-L182)

The `chunkDelay` constructor argument exists solely to make those inner checkpoints reachable in a test. With `Duration.zero` the loop never yields, so a cancellation arriving mid-render would only be observed at the next loop head; with a non-zero delay each chunk introduces an `await`, which both slows the mock and creates the event-loop turn in which a concurrently scheduled `token.cancel(...)` can land.

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L27-L43)

## Translating CancelledException into a Typed Failure

The port never lets a `CancelledException` escape. Two `try` blocks — one wrapping the pre-flight gate, one wrapping the whole render call — catch it and rethrow a `MarkdownConversionFailure.cancelled`. The translation is where cancellation stops being a Dart control-flow detail and becomes part of the package's failure taxonomy: the message is prefixed with `Conversion cancelled:` and embeds the exception's own message, the failing call's `id` is attached, and the token's `cancelReason` is copied into the failure so the *why* survives the boundary.

| Field | Value on a `cancelled` failure | Why it matters to a caller |
| --- | --- | --- |
| `kind` | `MarkdownFailureKind.cancelled` | The discriminator a `switch` branches on. |
| `recoverable` | `true` (hard-wired by the factory) | Tells a retry loop the same call may succeed later. |
| `cancelReason` | the token's reason, or `null` | Distinguishes a user abort from a timeout or shutdown signal. |
| `message` | `Conversion cancelled: <exception message>` | Human-readable log line. |
| `id` | the call's `id` | Correlates the abort with a specific scrape. |
| `inputBytes` / `limitBytes` | `null` | Cancellation is orthogonal to the size budget. |

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L99-L107), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L120-L129), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L60-L68), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L40-L41)

Because `recoverable` is `true` only for `cancelled` and `nativeUnavailable`, a scraper's error handling can treat an abort as "skip this page, keep crawling" without conflating it with a malformed document, which is marked non-recoverable.

Sources: [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L80-L98), [migration.md](docs/migration.md#L53-L58)

## Ordering: Cancellation Wins Over the Size Gate

The two execution controls are not peers — they are sequenced. The pre-flight `throwIfCancelled()` sits above the `effectiveLimit` resolution and the `byteLength` comparison, so an oversized document submitted with an already-cancelled token reports `cancelled`, not `inputTooLarge`. This is the load-bearing detail for a scraper that cancels a batch on shutdown: in-flight pages abort as cancellations even if they would also have violated the byte budget, and the resulting failures aggregate into one coherent `cancelled` bucket rather than a misleading mix.

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L99-L118)

## Verifying Responsiveness Offline

The contract tests pin two complementary cases, both running in-process with no native binary. The first cancels the token **before** the call and asserts the `cancelled` kind, which exercises the pre-flight gate. The second is the interesting one: it builds a mock with a 5 ms `chunkDelay`, schedules `token.cancel('mid-flight')` on an unawaited future 12 ms later, and submits a 200-character paragraph — long enough to span many 16-character chunks — then asserts the conversion aborts with `cancelled`. That test fails if any of the three checkpoint classes is removed.

| Test | Setup | Cancellation point exercised | Assertion |
| --- | --- | --- | --- |
| `a cancelled token aborts with the cancelled failure` | default mock, `CancelToken()..cancel('user aborted')` | pre-flight gate | `kind == cancelled` |
| `throwIfCancelled is honored mid-conversion` | `chunkDelay: 5ms`, cancel scheduled at 12 ms, 200-char body | render loop head and chunked writer | `kind == cancelled` |

Sources: [conversion_port_test.dart](test/conversion_port_test.dart#L75-L113)

## Opt-In at the Call Site

The bundled scraper consumer shows the intended usage shape: create a token, pass it alongside a byte budget, and let the port do the rest. The token there is never cancelled — which is the point. A production scraper would hold that token in a per-page context and cancel it from a shutdown handler, a timeout, or a user action, while the call site stays unchanged.

```dart
final token = CancelToken();
final result = await port.convert(
  id: 'scrape-1',
  html: html,
  maxInputBytes: 1024 * 1024,
  cancelToken: token,
);
```

Sources: [scraper_consumer.dart](example/scraper_consumer.dart#L13-L33)

One asymmetry is worth naming. `UnavailableMarkdownConversionPort` accepts a `cancelToken` to satisfy the contract but ignores it, because there is no work to interrupt: the call immediately throws `nativeUnavailable`. Cancellation therefore only becomes meaningful once a backend that actually performs work is behind the port, which is also why the mock is the vehicle for verifying the behavior offline.

Sources: [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L21-L35)

## Where to Go Next

Cancellation completes the pair of pre-conversion execution controls; the structured failure it produces is one of four kinds in the taxonomy. Read [Structured Failures and Recovery Semantics](11-structured-failures-and-recovery-semantics) for how `recoverable` drives retry decisions across all kinds. To see how a native-backed port reaches the same cancellation contract without leaking `dart:ffi`, continue to [Lazy and Idempotent Native Binary Initialization](12-lazy-and-idempotent-native-binary-initialization) and [Graceful Degradation via the Unavailable Port](13-graceful-degradation-via-the-unavailable-port). For the deterministic backend that makes these tests run with no download, see [Deterministic HTML Subset Rendering in the Mock Port](14-deterministic-html-subset-rendering-in-the-mock-port), and for the full offline suite, [Contract Tests and Malformed Input Boundary Fixtures](16-contract-tests-and-malformed-input-boundary-fixtures).