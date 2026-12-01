Every conversion in this library is bounded by an explicit, per-request input budget measured in **UTF-8 bytes**, not characters. This page documents how that budget is expressed on the request, how a port resolves the effective limit, the exact point at which oversized input is rejected, and the structured failure a caller receives. The design goal is a scraper that can tighten the limit for a known-bounded page and loosen it for a large document **without reconfiguring the port** — the limit travels with the call.

Sources: [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L1-L7)

## Where the Limit Lives on the Request

The size budget is a field on `MarkdownConversionRequest`, alongside the raw `html`. The field `maxInputBytes` is **nullable**, and that nullability is semantic rather than incidental: `null` means "unspecified," instructing the port to fall back to its own configured limit, while any non-null value is honored verbatim. The class also exposes a single canonical default, `defaultMaxInputBytes`, fixed at 10 MiB (`10 * 1024 * 1024`), which both the request layer and port constructors reference so there is one source of truth for the baseline budget.

Crucially, the size that is measured is the **UTF-8 byte length** of the HTML, computed by the `byteLength` getter as `utf8.encode(html).length`. This matters for a scraper ingesting non-ASCII pages: a string of 1,000 CJK characters is far larger on the wire than 1,000 ASCII characters, and the limit is enforced against the encoded byte count so the budget reflects real memory and transport cost rather than Dart's UTF-16 code-unit count.

Sources: [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L12-L33)

| Member | Type | Meaning |
| --- | --- | --- |
| `html` | `String` | The raw HTML to convert. |
| `maxInputBytes` | `int?` | Per-request byte budget; `null` defers to the port's configured limit. |
| `defaultMaxInputBytes` | `static const int` | The 10 MiB baseline, referenced by requests and port constructors. |
| `byteLength` | `int` (getter) | UTF-8 encoded byte length of `html`. |

## Resolving the Effective Limit

The `convert` method on `MarkdownConversionPort` accepts `maxInputBytes` as an optional named argument, mirroring the request field. The resolution rule is a single null-coalescing expression: the **effective limit** is the request's `maxInputBytes` when present, otherwise the port's own configured `maxInputBytes`. In the mock port, the constructor's `maxInputBytes` defaults to `MarkdownConversionRequest.defaultMaxInputBytes`, so an unconfigured port and an unspecified request both land on the same 10 MiB baseline.

The following diagram shows how a single call's inputs collapse into one effective limit before any rendering work begins.

```mermaid
flowchart TD
    A["convert(id, html, maxInputBytes?)"] --> B{"request.maxInputBytes<br/>non-null?"}
    B -- "yes" --> C["effectiveLimit =<br/>request.maxInputBytes"]
    B -- "no (null)" --> D["effectiveLimit =<br/>port.maxInputBytes"]
    C --> E["bytes = request.byteLength<br/>(UTF-8)"]
    D --> E
    E --> F{"bytes > effectiveLimit?"}
    F -- "yes" --> G["throw inputTooLarge<br/>(before conversion)"]
    F -- "no" --> H["render / convert"]
```

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L26-L42), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L30-L40)

## The "Honored Verbatim" Rule and Its Regression

A subtle but load-bearing guarantee is that a **non-null request limit is never mistaken for "omitted," even when it equals the default**. An earlier implementation treated a request value equal to `defaultMaxInputBytes` as unspecified, which meant a caller could not loosen a port constructed with a tight limit — the constructor's small budget silently won. The current rule fixes this: because the resolution is a pure null check, passing `maxInputBytes: MarkdownConversionRequest.defaultMaxInputBytes` explicitly overrides a tight port and restores the 10 MiB ceiling. The contract test named "an explicit per-request limit equal to the default loosens a tight port" pins this behavior against a port built with a 16-byte limit.

Sources: [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L16-L23), [conversion_port_test.dart](test/conversion_port_test.dart#L136-L151)

## Rejection Order and the Structured Failure

Ordering is deterministic and observable. Inside the mock's conversion path, the cancellation token is checked **first**, then the size limit is evaluated, and only then does rendering begin. This means an oversized input is rejected **before any conversion work** — the check sits at the top of `_convert`, ahead of `_render`. The comparison is strict (`bytes > effectiveLimit`), so an input whose byte length exactly equals the limit is accepted.

When the budget is exceeded, the port throws a typed `MarkdownConversionFailure` of kind `inputTooLarge`, constructed via the dedicated `MarkdownConversionFailure.inputTooLarge` factory. That failure carries the offending `inputBytes` and the `limitBytes` that was applied, both required, and is marked `recoverable: false` — re-running the same oversized call unchanged cannot succeed, so a retry loop should not attempt it. The `id` of the failing call is threaded through so the failure is traceable back to its originating request.

```mermaid
flowchart LR
    subgraph "MarkdownConversionFailure.inputTooLarge"
      K["kind = inputTooLarge"]
      R["recoverable = false"]
      IB["inputBytes (required)"]
      LB["limitBytes (required)"]
      ID["id of the call"]
    end
```

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L94-L118), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L16-L17), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L43-L78)

| Field | Value for `inputTooLarge` | Purpose |
| --- | --- | --- |
| `kind` | `MarkdownFailureKind.inputTooLarge` | Machine-readable discriminator to branch on. |
| `inputBytes` | measured UTF-8 length | The size that was rejected. |
| `limitBytes` | resolved effective limit | The budget that was exceeded. |
| `recoverable` | `false` | Signals a retry loop not to re-run unchanged. |
| `id` | the call's id | Correlates the failure to its request. |

## Verifying the Behavior

The size-limit contract is exercised entirely offline by the pure-Dart mock, with no native binary. Three cases bracket the behavior: a port built with `maxInputBytes: 16` rejects a clearly larger document with `inputTooLarge`; a port with `maxInputBytes: 1024` converts a small document normally; and the regression case confirms an explicit default-valued request limit loosens the tight 16-byte port. A scraper consumer demonstrates the intended usage by passing a per-call `maxInputBytes: 1024 * 1024` alongside its HTML, bounding a single page without touching port configuration.

Sources: [conversion_port_test.dart](test/conversion_port_test.dart#L115-L152), [scraper_consumer.dart](example/scraper_consumer.dart#L23-L30)

## Where to Go Next

The size limit is one of two execution controls applied before conversion; the other is cooperative interruption. Continue to [Cooperative Cancellation with CancelToken](10-cooperative-cancellation-with-canceltoken) to see how the token is checked ahead of the size gate. For the full failure surface that `inputTooLarge` belongs to, read [Structured Failures and Recovery Semantics](11-structured-failures-and-recovery-semantics). To understand how the request and result models fit together, see [Conversion Request and Result Models](8-conversion-request-and-result-models).