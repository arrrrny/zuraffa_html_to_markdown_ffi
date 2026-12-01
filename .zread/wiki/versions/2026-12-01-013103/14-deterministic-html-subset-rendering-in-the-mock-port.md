The `MockMarkdownConversionPort` is the offline verification engine of this package: a pure-Dart implementation of the `MarkdownConversionPort` contract that converts HTML to Markdown with **no native library and no download**, so contract tests and a scraper consumer's unit tests run anywhere the Dart VM runs. Its defining property is determinism — the same HTML input always yields the same Markdown output — achieved by implementing a small, explicitly bounded HTML subset (headings, paragraphs, links, images, lists, inline code) through a single-pass, character-level scanner rather than a real parsing backend. This page documents exactly which HTML the mock understands, how the scanner renders it, and how the surrounding contract (size limits, cancellation, chunked writes) keeps that rendering responsive and verifiable.

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L1-L12), [conversion_port_test.dart](test/conversion_port_test.dart#L39-L48)

## The Rendering Pipeline at a Glance

Before examining the subset rules, the following diagram shows the control flow a nominal conversion takes through the mock. A `convert` call first builds a `MarkdownConversionRequest`, dispatches on the scenario policy, enforces the byte limit, and then enters `_render` — the deterministic scanner that produces the final Markdown string.

```mermaid
flowchart TD
    A[convert: id, html, maxInputBytes, cancelToken] --> B[Build MarkdownConversionRequest]
    B --> C{Policy scenario}
    C -->|Nominal| D[Check cancelToken]
    C -->|Failing / Corrupt| E[Throw typed conversion failure]
    C -->|CrashAfter| F[Count calls, then convert or crash]
    D --> G{bytes > effectiveLimit?}
    G -->|Yes| H[Throw inputTooLarge]
    G -->|No| I[_render: single-pass scanner]
    I --> J[MarkdownConversionResult: markdown + id]
```

Every failure path exits as a typed `MarkdownConversionFailure` — never a bare exception — which is what makes the mock a drop-in contract double for the native-backed ports. The scenario dispatch itself is covered in depth on the [Scenario Replay with MockScenarioPolicy](15-scenario-replay-with-mockscenariopolicy) page; the remainder of this page focuses on the nominal rendering path.

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L51-L92), [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L26-L42)

## The Supported HTML Subset

The mock deliberately implements only the tags a scraper page realistically emits. The scanner recognizes six categories, each with a fixed Markdown mapping, and handles everything else by a documented fallback rule. This bounded scope is the source of the mock's determinism: there is no ambiguity, no locale, and no native allocator whose behavior could vary between runs.

| HTML input | Markdown output | Scanner behavior |
|---|---|---|
| `<h1>`…`<h6>` | `#` … `######` prefix | Flushes the pending paragraph, sets heading level, prefixes on close |
| `<p>`, `<div>` | Paragraph break | Flushes buffered text as one trimmed line |
| `<br>` | `  \n` (hard break) | Writes two spaces plus newline into the buffer |
| `<li>` | `- item` | Emits a bullet on `</li>` |
| `<a href="…">text</a>` | `[text](href)` | Writes `[` on open, `](href)` on close via `pendingLinkHref` |
| `<img src="…" alt="…">` | `![alt](src)` | Attribute extraction via `_attr` (double- or single-quoted) |
| `<code>` | `` ` `` wrapper | Emits a backtick on open (inline code kept simple) |
| `<head>`, `<title>`, `<script>`, `<style>` | (dropped) | Sets `inHead`, skipping all inner content |
| Unknown tags | inner text kept | Tag is ignored; text between tags still flows to the buffer |

Two subtleties are worth noting for anyone extending or testing the mock. First, attribute extraction is regex-based and accepts both quote styles, which is why the unclosed-tag fixture's `<img src="pic.png" alt="a picture">` correctly renders as `![a picture](pic.png)` — a regression guard against an earlier bug where `src`/`alt` were never extracted. Second, malformed input never crashes: an unclosed `<a>` or `<h2>` simply leaves the buffer unflushed-but-harmless, and the final `flushParagraph` after the loop guarantees *some* Markdown output.

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L193-L260), [boundary_fixtures_test.dart](test/boundary_fixtures_test.dart#L17-L27)

## Anatomy of the Single-Pass Scanner

`_render` is a hand-rolled scanner, not a parser: it walks the HTML string with an index `pos`, finds the next `<`, emits any preceding text to a `StringBuffer`, and interprets the tag name between `<` and `>`. Paragraph state lives in a single `buffer` plus a `flushParagraph` closure that trims and writes non-empty lines; heading state is a `headingLevel` integer; link state is a nullable `pendingLinkHref` that pairs an `<a>` open with its `</a>` close. Because the scanner is linear in the input length and holds no recursive structure, even the deep-nesting fixture (five nested `<div>`s) converts without any stack-overflow risk.

The scanner is also cancellation-aware at two granularities. The outer loop checks `cancelToken` (and optionally sleeps `chunkDelay`) before each tag, while `_writeChunked` pushes text into the buffer in **16-character chunks**, checking cancellation between chunks. This design means even a single enormous text node — the `'x' * 200` case in the contract tests — can be aborted mid-flight, which is precisely what the mid-conversion cancellation test exercises with a 5 ms `chunkDelay`.

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L132-L191), [conversion_port_test.dart](test/conversion_port_test.dart#L91-L112)

## Guardrails Around the Renderer

Determinism alone is not enough for a contract double; the mock must also honor the same execution controls as a production port. Three guardrails wrap the renderer. The **size limit** is resolved as `request.maxInputBytes ?? maxInputBytes` and checked against the UTF-8 byte length *before* rendering begins, so oversized input fails fast with `inputTooLarge` and never reaches the scanner. **Cancellation** is checked before rendering and again inside both the outer loop and `_writeChunked`, always surfacing as a structured `cancelled` failure carrying the `id` and `cancelReason`. Finally, `isSupported()` unconditionally returns `true`, because the mock's entire premise is that no native binary is required — a property the contract tests assert directly.

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L47-L130), [markdown_conversion_request.dart](lib/src/markdown_conversion_request.dart#L16-L32)

## Verifying the Subset Offline

The mock's subset behavior is pinned by two offline suites that require no native download. The contract tests in `conversion_port_test.dart` assert the headline guarantees — `<h1>Hello</h1><p>World</p>` deterministically yields `# Hello` and `World`, `isSupported` is `true` without a native library, and scripted failure scenarios surface structured failures. The boundary fixtures in `boundary_fixtures_test.dart` replay representative malformed pages — an unclosed-tags document, an empty document, and a deeply nested one — and require that each converts to *some* Markdown (possibly empty) rather than throwing. A genuine malformed-input *failure* is not the renderer's job; it is modeled separately by the corrupt-boundary scenario policy.

Sources: [conversion_port_test.dart](test/conversion_port_test.dart#L1-L15), [boundary_fixtures_test.dart](test/boundary_fixtures_test.dart#L1-L8), [boundary_fixtures_test.dart](test/boundary_fixtures_test.dart#L40-L52)

## Scope Boundary: Mock Evidence Is Not Production Evidence

One caveat governs everything above. The mock's determinism and its `MockScenarioPolicy` scenarios make it an excellent offline contract double, but mock evidence does **not** substitute for named production or visual verification on a real platform adapter — the migration guide states this explicitly. Treat the mock as the executable specification of the port's behavior, and treat native-adapter verification as a separate, explicitly reported obligation.

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L10-L11), [migration.md](docs/migration.md#L91-L95)

## Where to Go Next

Having seen how the mock renders a bounded HTML subset deterministically, continue with [Scenario Replay with MockScenarioPolicy](15-scenario-replay-with-mockscenariopolicy) to learn how the nominal, failing, corrupt-boundary, and crash-after scenarios are selected and replayed. For the full picture of how the offline suites pin the mock's behavior against malformed inputs, see [Contract Tests and Malformed Input Boundary Fixtures](16-contract-tests-and-malformed-input-boundary-fixtures). To understand why the mock can stand in for a native backend at all, revisit [Platform-Neutral Port Architecture](5-platform-neutral-port-architecture) and [Decoupling Native FFI from Domain Contracts](6-decoupling-native-ffi-from-domain-contracts).