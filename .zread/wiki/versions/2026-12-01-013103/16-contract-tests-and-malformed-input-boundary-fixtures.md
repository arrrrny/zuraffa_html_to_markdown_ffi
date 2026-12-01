This page documents the two offline test suites that pin the behavior of the v8 markdown conversion port and the malformed-input fixtures that guard its boundary handling. Together they form the verification backbone of the library: one suite proves the **port contract** holds before any native binary exists, and the other proves the pure-Dart mock survives the malformed HTML a real scraper page can throw at it. Both run entirely in-process with **no native download**, which is what makes them usable as RED tests and as a scraper consumer's own unit-test substrate.

Sources: [conversion_port_test.dart](test/conversion_port_test.dart#L1-L15), [boundary_fixtures_test.dart](test/boundary_fixtures_test.dart#L1-L15)

## Two Suites, One Verification Strategy

The test directory splits verification into two files with distinct responsibilities. `conversion_port_test.dart` holds the **contract tests** — the RED tests that pin the behavior the port must provide before any implementation exists. `boundary_fixtures_test.dart` holds the **boundary tests** that feed representative malformed documents through the mock and assert it degrades gracefully rather than crashing. The boundary suite is explicit that a real malformed-input *failure* is a separate concern, modeled by the corrupt-boundary `MockScenarioPolicy` and covered in the contract suite, not by the fixtures themselves.

Sources: [conversion_port_test.dart](test/conversion_port_test.dart#L1-L15), [boundary_fixtures_test.dart](test/boundary_fixtures_test.dart#L1-L8)

The following diagram shows how the two suites relate to the components under test. The contract suite drives the mock, the unavailable port, and the native lifecycle directly; the boundary suite drives only the mock, feeding it fixture files from disk.

```mermaid
flowchart TD
    subgraph Contract["conversion_port_test.dart"]
        C1["pure-Dart mock group"]
        C2["cancellation group"]
        C3["size limits group"]
        C4["unavailable native binary group"]
        C5["lazy native-binary lifecycle group"]
    end
    subgraph Boundary["boundary_fixtures_test.dart"]
        B1["unclosed tags"]
        B2["links and images"]
        B3["empty / whitespace"]
        B4["deep nesting"]
    end
    Mock["MockMarkdownConversionPort"]
    Unavail["UnavailableMarkdownConversionPort"]
    Life["NativeLifecycle + CountingBackend"]
    Fix["fixtures/*.html"]

    C1 --> Mock
    C2 --> Mock
    C3 --> Mock
    C4 --> Unavail
    C5 --> Life
    B1 --> Mock
    B2 --> Mock
    B3 --> Mock
    B4 --> Mock
    Fix --> B1
    Fix --> B3
    Fix --> B4
```

Sources: [conversion_port_test.dart](test/conversion_port_test.dart#L38-L201), [boundary_fixtures_test.dart](test/boundary_fixtures_test.dart#L14-L53)

## The Contract Test Suite

The contract suite is organized into five `group` blocks, each pinning one axis of the port's promised behavior. Every failure assertion checks the machine-readable `kind` discriminator on a `MarkdownConversionFailure` rather than a bare exception, which is the whole point of the structured-failure taxonomy. The table below maps each group to the behavior it locks down and the failure kind it expects.

| Group | Behavior pinned | Expected outcome |
|---|---|---|
| pure-Dart mock | deterministic conversion, `isSupported` true, scripted failure | markdown output / `MarkdownFailureKind.conversion` |
| cancellation | pre-cancelled token and mid-flight cancel | `MarkdownFailureKind.cancelled` |
| size limits | oversized rejection, in-limit success, per-request loosening | `MarkdownFailureKind.inputTooLarge` / success |
| unavailable native binary | no backend surfaces typed failure, not a crash | `MarkdownFailureKind.nativeUnavailable` |
| lazy native-binary lifecycle | load-once idempotence, retry after failed load | `loadCount` assertions |

Sources: [conversion_port_test.dart](test/conversion_port_test.dart#L38-L201), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L11-L24)

### The CountingBackend Test Double

The lifecycle group does not exercise a real native library. Instead it uses a `CountingBackend` test double that implements `NativeBackend`, increments a `loadCount` on every `load()`, and can be told to fail its first load via `failFirst`. This double is what lets the suite assert two subtle lifecycle guarantees offline: that construction loads nothing (laziness), that repeated `initialize()` calls load exactly once (idempotence), and that a failed first load is retried on the next `initialize()` rather than being permanently poisoned.

Sources: [conversion_port_test.dart](test/conversion_port_test.dart#L22-L36), [conversion_port_test.dart](test/conversion_port_test.dart#L171-L200)

### Cancellation and Size-Limit Mechanics

Two contract tests deserve special attention because they exercise timing and boundary arithmetic rather than static outcomes. The mid-flight cancellation test constructs a mock with a `chunkDelay` of 5 ms and cancels the token after 12 ms, relying on the mock's chunked writer to call `throwIfCancelled()` between chunks so a single large text node stays responsive. The size-limit group includes a regression test proving that a per-request limit equal to `defaultMaxInputBytes` is honored verbatim — a non-null request limit now loosens a tight constructor limit instead of being mistaken for "unspecified."

Sources: [conversion_port_test.dart](test/conversion_port_test.dart#L91-L112), [conversion_port_test.dart](test/conversion_port_test.dart#L136-L151), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L132-L149)

## Malformed Input Boundary Fixtures

The boundary suite reads three HTML files from `test/fixtures/` and asserts the mock converts each without an unhandled exception. The design principle is that malformed input should produce *some* Markdown — possibly empty — rather than a crash. The table below summarizes each fixture, the malformation it represents, and the assertion that guards it.

| Fixture | Malformation | Assertion |
|---|---|---|
| `malformed_unclosed.html` | unclosed `<h2>`, `<p>`, `<a>`, `<li>` tags | markdown is a `String` and contains `![a picture](pic.png)` |
| `malformed_empty.html` | body of only whitespace | `markdown.trim()` is empty |
| `malformed_deep_nesting.html` | five nested `<div>` layers | markdown contains `deep text` |

Sources: [boundary_fixtures_test.dart](test/boundary_fixtures_test.dart#L17-L52), [malformed_unclosed.html](test/fixtures/malformed_unclosed.html#L1-L13), [malformed_empty.html](test/fixtures/malformed_empty.html#L1-L10), [malformed_deep_nesting.html](test/fixtures/malformed_deep_nesting.html#L1-L9)

### The Unclosed-Tag Regression Guard

The unclosed fixture is more than a crash guard. Its assertion that the output contains `![a picture](pic.png)` is a deliberate regression guard for an `_attr` bug where `src` and `alt` were never extracted, which previously rendered the degenerate `![]()`. The fixture therefore pins correct attribute extraction on an `<img>` that sits inside otherwise-unclosed markup, combining two boundary concerns in one document.

Sources: [boundary_fixtures_test.dart](test/boundary_fixtures_test.dart#L17-L27), [malformed_unclosed.html](test/fixtures/malformed_unclosed.html#L5-L11), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L236-L239)

### Why Malformed Input Has Two Homes

It is intentional that malformed input appears in both suites but means different things in each. In the boundary suite, malformed HTML is *tolerated* — the mock's tolerant renderer skips head content, ignores unknown tags while keeping inner text, and flushes whatever paragraph buffer remains, so unclosed and empty documents still yield output. In the contract suite, a malformed-input *failure* is *modeled* on demand through `MockScenarioPolicy`, which throws a structured `MarkdownConversionFailure` of kind `conversion` for the corrupt-boundary scenario. The boundary suite's header comment states this division explicitly.

Sources: [boundary_fixtures_test.dart](test/boundary_fixtures_test.dart#L1-L8), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L61-L77), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L193-L245)

## Running and Extending the Suites

Both suites depend only on `package:test` and the library's public barrel export, plus `package:zuraffa` for the `NativeBackend` and `CancelToken` types in the contract suite. Because the mock needs no native library, the suites run with a plain `dart test` and are safe to wire into a scraper consumer's own test run. To extend boundary coverage, add a new HTML file under `test/fixtures/` and a matching `test` block in `boundary_fixtures_test.dart` that reads it and asserts the mock returns a `String` without throwing; to extend the contract, add an assertion inside the relevant `group` that checks the `kind` discriminator rather than a message string.

Sources: [conversion_port_test.dart](test/conversion_port_test.dart#L16-L20), [boundary_fixtures_test.dart](test/boundary_fixtures_test.dart#L9-L15), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L1-L12)

## Where to Go Next

Having verified the port contract and its boundary behavior, continue with [Linting Rules and Static Analysis Standards](17-linting-rules-and-static-analysis-standards) to see how static analysis enforces the same invariants at author time. To understand the failure kinds these tests assert against in depth, read [Structured Failures and Recovery Semantics](11-structured-failures-and-recovery-semantics), and for the mock behaviors the fixtures and contract groups drive, see [Deterministic HTML Subset Rendering in the Mock Port](14-deterministic-html-subset-rendering-in-the-mock-port) and [Scenario Replay with MockScenarioPolicy](15-scenario-replay-with-mockscenariopolicy).