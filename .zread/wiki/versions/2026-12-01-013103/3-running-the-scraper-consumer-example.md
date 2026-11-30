This page walks a first-time developer through running `example/scraper_consumer.dart`, the smallest end-to-end program in this package. The example exists to prove one architectural claim: a scraper can replace the legacy `package:html_to_markdown_ffi/html_to_markdown.dart` import with the v8 **MarkdownConversionPort** and get the same HTML-in / Markdown-out behavior, while gaining opt-in cancellation and input-size limits. Because the example wires the **pure-Dart mock port**, it needs no native binary, no download, and no platform setup — you can run it on any machine that has the Dart SDK.

Sources: [scraper_consumer.dart](example/scraper_consumer.dart#L1-L17), [pubspec.yaml](pubspec.yaml#L1-L29)

## What the Example Actually Does

The program is deliberately tiny: construct a port, define one HTML fragment, call `convert` with a size bound and a cancellation token, then print the Markdown. Reading it top to bottom is the fastest way to internalize the v8 call shape, so the whole flow is worth tracing before you run anything.

```mermaid
flowchart TD
    A["main() starts"] --> B["Create MockMarkdownConversionPort"]
    B --> C["Define scraper HTML fragment"]
    C --> D["Create CancelToken"]
    D --> E["await port.convert(id, html, maxInputBytes, cancelToken)"]
    E --> F{"Succeeds?"}
    F -- Yes --> G["print(result.markdown)"]
    F -- No --> H["MarkdownConversionFailure thrown"]
```

The key substitution is visible in the imports: the legacy single-function `convert(html)` becomes a method on a port, `port.convert(id:, html:)`, and the two new controls (`maxInputBytes`, `cancelToken`) are passed only because this scraper wants them. A caller that does not need them simply omits them.

Sources: [scraper_consumer.dart](example/scraper_consumer.dart#L13-L34), [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L26-L42)

## Prerequisites

Before running, confirm the toolchain and the dependency are in place. The package targets a modern Dart SDK and depends on `zuraffa` for the shared v8 primitives (`CancelToken`, failure taxonomy, mock policies).

| Requirement | Value | Where it is declared |
|---|---|---|
| Dart SDK | `^3.11.0` | `environment.sdk` |
| Runtime dependency | `zuraffa: 8.0.0-dev.1` | `dependencies` |
| Native binary | **Not required** (mock port) | example wiring |
| Flutter | **Not required** (Flutter-free package) | package description |

If dependencies are not yet resolved, run `dart pub get` in the repository root first; then the example is ready to execute.

Sources: [pubspec.yaml](pubspec.yaml#L21-L33), [scraper_consumer.dart](example/scraper_consumer.dart#L14-L17)

## Step 1 — Run the Program

From the repository root, execute the example with the standard Dart run command (also documented in the file header):

```bash
dart run example/scraper_consumer.dart
```

The mock's `isSupported()` always returns `true`, so there is no host capability gate to satisfy and nothing to configure. The program runs to completion and prints one Markdown string.

Sources: [scraper_consumer.dart](example/scraper_consumer.dart#L9-L17), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L47-L48)

## Step 2 — Read the Output

For the hard-coded fragment `<h1>Product</h1><p>Price: <b>$9.99</b></p><ul><li>Fast</li><li>Cheap</li></ul>`, the deterministic mock renders the small HTML subset it supports (headings, paragraphs, lists, links, images, code). Unknown tags such as `<b>` are ignored but their inner text is kept, so the expected printed Markdown is:

```markdown
# Product
Price: $9.99
- Fast
- Cheap
```

This is the "same HTML in, same Markdown out" guarantee in miniature: the parser behavior is unchanged from the legacy path, only the call shape differs.

Sources: [scraper_consumer.dart](example/scraper_consumer.dart#L19-L33), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L151-L248)

## Step 3 — Understand the Parameters You Passed

The example opts into both v8 controls. The table below maps each argument to its runtime effect so you can see exactly what the scraper is asking for.

| Argument | Value in example | Effect |
|---|---|---|
| `id` | `'scrape-1'` | Identifies the call in results and failure messages |
| `html` | product fragment | The input converted to Markdown |
| `maxInputBytes` | `1024 * 1024` (1 MiB) | Rejects larger input with `inputTooLarge` **before** conversion |
| `cancelToken` | `CancelToken()` | Cooperatively aborts the conversion if cancelled |

Omitting `maxInputBytes` (passing `null`) tells the port to apply its own configured limit, which defaults to 10 MiB. Passing a non-null value is honored verbatim, letting a scraper tighten the bound for a known-small page without reconfiguring the port.

Sources: [scraper_consumer.dart](example/scraper_consumer.dart#L23-L30), [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L16-L32)

## Before and After: Legacy vs. v8 Call Shape

The example is best understood as a diff against the legacy API. This is the same comparison the migration guide draws, condensed to what the example demonstrates.

| Concern | Legacy `html_to_markdown_ffi` | This example (v8) |
|---|---|---|
| Import | `package:html_to_markdown_ffi/html_to_markdown.dart` | `package:zuraffa_html_to_markdown_ffi/...` |
| Call | `convert(html)` | `port.convert(id:, html:, maxInputBytes:, cancelToken:)` |
| Result | Markdown string | `MarkdownConversionResult.markdown` |
| Cancellation | none | opt-in `CancelToken` |
| Size limit | none | opt-in `maxInputBytes` |
| Test/runtime backend | real native library | pure-Dart mock |

Sources: [scraper_consumer.dart](example/scraper_consumer.dart#L1-L17), [migration.md](docs/migration.md#L17-L49)

## Troubleshooting

Because the example uses the mock, most failures are environmental rather than conversion-related. The v8 contract also guarantees that any conversion problem surfaces as a typed `MarkdownConversionFailure`, never a bare exception, so a real scraper can branch on `kind`.

| Symptom | Likely cause | Resolution |
|---|---|---|
| `dart: command not found` | Dart SDK missing | Install an SDK matching `^3.11.0` |
| Resolution / version errors | Dependencies not fetched or `zuraffa` mismatch | Run `dart pub get`; confirm `zuraffa: 8.0.0-dev.1` |
| `MarkdownConversionFailure(inputTooLarge)` | Input exceeded `maxInputBytes` | Raise the limit or trim/split the page |
| `MarkdownConversionFailure(cancelled)` | The `CancelToken` was cancelled | Skip the page; cancelled is recoverable |
| Output differs from sample | Fragment edited | Restore the exact HTML from the example |

The mock never throws `nativeUnavailable` (it needs no binary), so that kind only appears once you wire a native-backed adapter.

Sources: [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L11-L24), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L99-L118), [migration.md](docs/migration.md#L51-L71)

## Where to Go Next

Having run the example, the natural progression is to learn the contract you just called, then the models it exchanges, then how to swap the mock for a real backend. Recommended reading order from the catalog:

1. [The MarkdownConversionPort Contract](7-the-markdownconversionport-contract) — the full method contract and guarantees.
2. [Conversion Request and Result Models](8-conversion-request-and-result-models) — the request/result shapes used above.
3. [Per-Request Input Sizing and UTF-8 Byte Limits](9-per-request-input-sizing-and-utf-8-byte-limits) — how `maxInputBytes` is measured and enforced.
4. [Cooperative Cancellation with CancelToken](10-cooperative-cancellation-with-canceltoken) — how the token aborts work mid-flight.
5. [Deterministic HTML Subset Rendering in the Mock Port](14-deterministic-html-subset-rendering-in-the-mock-port) — why the output looks the way it does.
6. [Migrating from Legacy html_to_markdown_ffi](4-migrating-from-legacy-html_to_markdown_ffi) — the full swap for a production scraper.