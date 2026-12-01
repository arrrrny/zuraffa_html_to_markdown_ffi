Every conversion in `zuraffa_html_to_markdown_ffi` is described by two small, immutable value models: `MarkdownConversionRequest` carries what goes **in** (raw HTML plus an optional size ceiling), and `MarkdownConversionResult` carries what comes **out** on success (Markdown text plus optional metadata and a correlation id). This page dissects both models field by field, explains the deliberate `null` semantics of the request's size limit, and shows how the `id` you supply threads through the result so you can trace a single scrape from call to output. Both types are exported from the package barrel, so a single import gives you the models alongside the port itself.

Sources: [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L1-L33), [markdown_conversion_result.dart](lib/src/markdown_conversion_result.dart#L1-L21), [zuraffa_html_to_markdown_ffi.dart](lib/zuraffa_html_to_markdown_ffi.dart#L31-L37)

## Why Two Tiny Models Instead of Loose Parameters

The models exist because the package's design goal is a **typed, mockable boundary**: domain code depends on `MarkdownConversionPort`, never on `dart:ffi`, and every input and output is a named, inspectable value rather than an anonymous string. `MarkdownConversionRequest` is a `const`-constructible class with two `final` fields, and `MarkdownConversionResult` is the same shape with three `final` fields — neither has methods beyond a single derived getter, and neither can be mutated after construction. That immutability is what lets a mock port, a native adapter, and a test double all exchange data without defensive copying.

Sources: [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L11-L33), [markdown_conversion_result.dart](lib/src/markdown_conversion_result.dart#L4-L21), [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L1-L16)

An important nuance for beginners: the public `convert(...)` method does **not** take a `MarkdownConversionRequest` object. It takes flat named arguments (`id`, `html`, `maxInputBytes`, `cancelToken`), and a compliant implementation such as `MockMarkdownConversionPort` constructs the request internally as a carrier before doing any work. The request model is therefore best understood as the **canonical in-flight representation** of a call's inputs — the thing the size check and the renderer read from — rather than a parameter you must build yourself.

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L26-L42), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L51-L60)

The diagram below shows the full data path: your named arguments become a request inside the port, the port either returns a result or throws a typed failure, and the `id` you passed is echoed on whichever branch occurs.

```mermaid
flowchart TD
    Caller["Your code: port.convert(id:, html:, maxInputBytes:, cancelToken:)"] --> Build["Implementation builds MarkdownConversionRequest(html, maxInputBytes)"]
    Build --> Port["MarkdownConversionPort.convert"]
    Port -->|Success| Result["MarkdownConversionResult(markdown, metadata?, id)"]
    Port -->|Any failure| Failure["MarkdownConversionFailure(kind, message, id, ...)"]
    Result --> CallerOut["You read result.markdown / result.metadata / result.id"]
    Failure --> CallerErr["You branch on failure.kind (see Structured Failures)"]
```

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L51-L77), [markdown_conversion_result.dart](lib/src/markdown_conversion_result.dart#L15-L20), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L26-L58)

## Anatomy of `MarkdownConversionRequest`

The request has exactly two fields and one derived getter, all `final`, plus a `const` constructor — so a request is a compile-time constant whenever its arguments are constants. The table below is the complete surface area; there is nothing hidden.

| Member | Type | Required? | Meaning for a beginner |
| :--- | :--- | :--- | :--- |
| `html` | `String` | Yes (`required`) | The raw HTML document to convert. It is stored verbatim; the model performs no parsing or normalization. |
| `maxInputBytes` | `int?` | No (defaults to `null`) | The per-request size ceiling in bytes. `null` means "unspecified — use the port's own configured limit". |
| `MarkdownConversionRequest.defaultMaxInputBytes` | `static const int` | — | The fallback default, `10 * 1024 * 1024` (10 MiB), used by ports such as the mock when no limit is given. |
| `byteLength` | `int` (getter) | — | The UTF-8 encoded length of `html`, computed on demand via `utf8.encode(html).length`. |

Sources: [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L11-L33)

Two of these members deserve emphasis because they are the ones beginners most often misread. First, `maxInputBytes` is **nullable on purpose**: it is a three-state value, not a simple number, and the third state (a non-null value that happens to equal the default) is explicitly honored rather than collapsed into "omitted". Second, `byteLength` is a **getter, not a stored field** — it re-encodes the string each time it is read, so it reflects the exact UTF-8 size of the HTML you supplied, including any multi-byte characters.

Sources: [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L16-L32)

## The Three States of `maxInputBytes`

Because the request is the only place a per-call limit is expressed, its `null` handling is a contract in its own right. The port resolves the effective limit with a single null-coalescing expression — `request.maxInputBytes ?? maxInputBytes` — which produces three distinct behaviors that you should internalize before writing a scraper.

| Request value | Effective limit | What happens |
| :--- | :--- | :--- |
| `null` (omitted) | The port's configured `maxInputBytes` | The port decides. `MockMarkdownConversionPort` defaults this to `MarkdownConversionRequest.defaultMaxInputBytes` (10 MiB). |
| A non-null value **below** the port default | That value, verbatim | Tightens the ceiling for this call only — useful for a known-small page. |
| A non-null value **equal to** `defaultMaxInputBytes` | That value, verbatim | Loosens a tightly-constructed port. This case is a documented regression guard, not an accident. |

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L109-L118), [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L16-L29), [conversion_port_test.dart](test/conversion_port_test.dart#L136-L151)

The third row is worth a second look because it is counter-intuitive. A port constructed as `MockMarkdownConversionPort(maxInputBytes: 16)` is deliberately tight; passing `maxInputBytes: MarkdownConversionRequest.defaultMaxInputBytes` on the request overrides that tightness for one call, and the contract test at `conversion_port_test.dart` pins this so the behavior cannot silently regress. The doc comment on the field states the rule plainly: a non-null value is honored verbatim, "including one equal to `defaultMaxInputBytes`", so it is never mistaken for "omitted".

Sources: [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L16-L23), [conversion_port_test.dart](test/conversion_port_test.dart#L136-L151)

For the full mechanics of how the limit is enforced — UTF-8 encoding, comparison order, and the `inputTooLarge` failure that carries `inputBytes` and `limitBytes` — continue to [Per-Request Input Sizing and UTF-8 Byte Limits](9-per-request-input-sizing-and-utf-8-byte-limits). This page only establishes what the request model stores.

Sources: [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L1-L7), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L43-L47)

## Anatomy of `MarkdownConversionResult`

The result is the success counterpart to the request: a `const`-constructible value with a required `markdown` string and two optional fields. There is no `kind`, no error channel, and no `null` markdown — if you hold a `MarkdownConversionResult`, the conversion succeeded and `markdown` is a real (possibly empty) string.

| Member | Type | Required? | Meaning for a beginner |
| :--- | :--- | :--- | :--- |
| `markdown` | `String` | Yes (`required`) | The produced Markdown. An empty or whitespace-only input yields an empty string, never `null`. |
| `metadata` | `Map<String, Object?>?` | No (defaults to `null`) | Extracted page metadata **when the backend produced any**. `null` means "this backend supplied none". |
| `id` | `String?` | No (defaults to `null`) | The id of the conversion call that produced this result, echoed back for correlation. |

Sources: [markdown_conversion_result.dart](lib/src/markdown_conversion_result.dart#L4-L21)

The `metadata` field is the one to treat with the most caution as a beginner. It is typed as an optional map of `Object?` values precisely because it is **backend-dependent**: the contract permits a backend to return metadata, but nothing in this repository does. The only in-repo producer, `MockMarkdownConversionPort`, returns `MarkdownConversionResult(markdown: markdown, id: id)` — `metadata` is left at its `null` default. Code that assumes a non-null map will therefore fail against the mock and against `UnavailableMarkdownConversionPort`, which never returns a result at all.

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L120-L122), [markdown_conversion_result.dart](lib/src/markdown_conversion_result.dart#L9-L10), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L24-L35)

Note the asymmetry between the two models: the request's `maxInputBytes` is `int?` where `null` is a **meaningful instruction** ("defer to the port"), while the result's `metadata` and `id` are nullable simply because they are **optional payloads**. Reading `null` in a request as "use the default" and `null` in a result as "absent" is the correct mental model.

Sources: [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L16-L23), [markdown_conversion_result.dart](lib/src/markdown_conversion_result.dart#L9-L20)

## The `id`: One Correlation Thread Across Request, Result, and Failure

The `id` is not stored on `MarkdownConversionRequest` — it is a separate named argument to `convert(...)` — but it is the value that ties the whole call together, and it appears on **both** outcome models. On success it is copied into `MarkdownConversionResult.id`; on failure it is copied into `MarkdownConversionFailure.id`. That means a single identifier like `'scrape-1'` or a URL hash lets you match a log line, a stored result, and an error report to the same page fetch.

Sources: [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L26-L42), [markdown_conversion_result.dart](lib/src/markdown_conversion_result.dart#L12-L20), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L32-L35)

```mermaid
flowchart LR
    Id["id: 'scrape-1'"] --> Req["convert(id: 'scrape-1', html: ...)"]
    Req --> Ok["MarkdownConversionResult.id = 'scrape-1'"]
    Req --> Err["MarkdownConversionFailure.id = 'scrape-1'"]
    Ok --> Log["Correlate output row / log entry"]
    Err --> Log2["Correlate error report / retry decision"]
```

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L94-L129), [unavailable_markdown_conversion_port.dart](lib/src/unavailable_markdown_conversion_port.dart#L30-L35)

In practice the `id` is optional on the result and failure types (`String?`) only because a backend may be unable to determine it; the in-repo implementations always populate it, as the mock does when it rethrows a cancellation or size failure with `id: id`. For the recovery semantics attached to each failure kind, see [Structured Failures and Recovery Semantics](11-structured-failures-and-recovery-semantics).

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L99-L118), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L1-L9)

## Using the Models in Practice

A complete round trip is short enough to read in one sitting: you call `convert` with named arguments, receive a `MarkdownConversionResult`, and read `.markdown` (plus `.metadata` / `.id` only if you need them). The example consumer shipped with this package does exactly this, bounding the call at 1 MiB and passing a `CancelToken` it never cancels — both extras are opt-in.

```dart
final MarkdownConversionPort port = MockMarkdownConversionPort();

final result = await port.convert(
  id: 'scrape-1',
  html: '<h1>Product</h1><p>Price: <b>$9.99</b></p>',
  maxInputBytes: 1024 * 1024,
  cancelToken: CancelToken(),
);

print(result.markdown);        // required, always a String
// result.metadata -> null with the mock (no backend metadata)
// result.id       -> 'scrape-1'
```

Sources: [scraper_consumer.dart](example/scraper_consumer.dart#L13-L34), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L120-L122)

If you are arriving from the legacy `html_to_markdown_ffi` package, the migration is a change of shape rather than of behavior: the old top-level `convert(html)` returning a bare string becomes `port.convert(id:, html:)` returning a result object, and you read `.markdown` from it. The migration guide states the invariant explicitly — the same HTML yields the same Markdown, and cancellation and size limits are opt-in.

Sources: [migration.md](docs/migration.md#L17-L25), [migration.md](docs/migration.md#L35-L49)

## Common Beginner Pitfalls

The models are small, but four mistakes account for nearly every confused first hour with them. Each row below is a behavior you can verify directly in the source.

| Pitfall | Why it is wrong | Correct approach |
| :--- | :--- | :--- |
| Treating `maxInputBytes: null` as "no limit" | `null` means "unspecified"; the port still applies its own configured ceiling (10 MiB by default in the mock). | Pass an explicit large value if you truly want a high ceiling, or accept the port default. |
| Assuming `maxInputBytes` equal to the default is ignored | A non-null value is honored verbatim, including one equal to `defaultMaxInputBytes`. | Rely on it to loosen a tight port; a regression test pins this. |
| Expecting `result.metadata` to be a populated map | No in-repo backend produces metadata; the mock leaves it `null`. | Guard with `result.metadata?['key']` or skip metadata entirely. |
| Expecting `result.markdown` to be `null` for empty input | An empty document converts to an empty string, not `null`. | Test with `result.markdown.trim().isEmpty`. |

Sources: [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L16-L29), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L109-L122), [markdown_conversion_result.dart](lib/src/markdown_conversion_result.dart#L9-L20), [boundary_fixtures_test.dart](test/boundary_fixtures_test.dart#L40-L44)

The empty-input case is covered by a boundary fixture test that feeds `malformed_empty.html` through the port and asserts `r.markdown.trim()` is empty — confirming that "no content" is modeled as an empty `String` on the result, never as an absent value.

Sources: [boundary_fixtures_test.dart](test/boundary_fixtures_test.dart#L40-L44), [markdown_conversion_result.dart](lib/src/markdown_conversion_result.dart#L6-L7)

## Where to Go Next

With the request and result models understood, the natural next step is the limit that the request expresses, then the cancellation handle that the call accepts, and finally the failure type that mirrors the result on the error path:

- **Continue the contracts group**:
  - [The MarkdownConversionPort Contract](7-the-markdownconversionport-contract) — the method that consumes these models.
  - [Per-Request Input Sizing and UTF-8 Byte Limits](9-per-request-input-sizing-and-utf-8-byte-limits) — how `maxInputBytes` and `byteLength` are enforced.
  - [Cooperative Cancellation with CancelToken](10-cooperative-cancellation-with-canceltoken) — the fourth `convert` argument.
- **Then move to the failure and lifecycle group**:
  - [Structured Failures and Recovery Semantics](11-structured-failures-and-recovery-semantics) — the error-side counterpart of `MarkdownConversionResult`.
  - [Lazy and Idempotent Native Binary Initialization](12-lazy-and-idempotent-native-binary-initialization) and [Graceful Degradation via the Unavailable Port](13-graceful-degradation-via-the-unavailable-port) — the backends that produce these models.
- **Verify offline**:
  - [Deterministic HTML Subset Rendering in the Mock Port](14-deterministic-html-subset-rendering-in-the-mock-port) and [Contract Tests and Malformed Input Boundary Fixtures](16-contract-tests-and-malformed-input-boundary-fixtures) — where the result values you read here are actually asserted.