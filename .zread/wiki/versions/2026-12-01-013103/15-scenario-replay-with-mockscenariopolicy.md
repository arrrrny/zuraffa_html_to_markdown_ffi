A **MockScenarioPolicy** turns the pure-Dart mock port into a *replayable* test double: instead of always converting successfully, the mock re-enacts one of four scripted backend behaviors — nominal success, structured failure, corrupt-boundary rejection, or a delayed crash — so a scraper consumer's tests can exercise the port's failure and recovery paths entirely offline. This page explains what the policy is, how `MockMarkdownConversionPort` dispatches on it, and how each variant maps to a concrete outcome. It assumes you already understand the port contract from [The MarkdownConversionPort Contract](7-the-markdownconversionport-contract) and the deterministic rendering covered in [Deterministic HTML Subset Rendering in the Mock Port](14-deterministic-html-subset-rendering-in-the-mock-port).

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L1-L12)

## The Policy as a Closed Scenario Set

`MockScenarioPolicy` is not defined in this repository — it is a v8 primitive imported from the `zuraffa` package alongside `CancelToken`, and this package pins that dependency explicitly. The policy is a **sealed union** of exactly four sibling variants, which is what lets the mock's `switch` be exhaustive with no default branch. Each variant is constructed through a root factory (`MockScenarioPolicy.nominal()`, `.failing()`, `.corruptBoundary()`, `.crashAfter(n)`), and Dart 3 dot-shorthand lets you write `.failing()` in a context that already expects a `MockScenarioPolicy`. Because the union is sealed, adding a fifth scenario would force every `switch` over it — including the mock's dispatch — to be revisited at compile time.

Sources: [pubspec.yaml](pubspec.yaml#L28-L37), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L14-L16)

| Variant | Factory | Payload | Replayed behavior |
| --- | --- | --- | --- |
| `MockNominalScenario` | `MockScenarioPolicy.nominal()` | none | Converts HTML to Markdown normally |
| `MockFailingScenario` | `MockScenarioPolicy.failing()` | none | Throws a `conversion` failure immediately |
| `MockCorruptBoundaryScenario` | `MockScenarioPolicy.corruptBoundary()` | none | Throws a `conversion` failure (malformed input) |
| `MockCrashAfterScenario` | `MockScenarioPolicy.crashAfter(n)` | `callsBeforeCrash` | Succeeds `n` times, then throws a `conversion` failure |

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L61-L76)

## How the Mock Replays a Scenario

The replay mechanism lives in a single `switch` expression inside `convert`. The mock is constructed with a policy that **defaults to `MockScenarioPolicy.nominal()`**, so a bare `MockMarkdownConversionPort()` always takes the happy path; supplying a policy is the only knob that changes the scenario. When `convert` runs, it first builds a `MarkdownConversionRequest` (so size-limit and cancellation handling stay identical across scenarios), then branches on the policy variant. The nominal and crash-after variants delegate to the internal `_convert` pipeline, while the failing and corrupt-boundary variants short-circuit by throwing a `MarkdownConversionFailure.conversion` before any rendering occurs.

```mermaid
flowchart TD
    A["convert(id, html, ...)"] --> B["build MarkdownConversionRequest"]
    B --> C{"switch (policy)"}
    C -->|MockNominalScenario| D["_convert → render"]
    C -->|MockFailingScenario| E["throw conversion failure"]
    C -->|MockCorruptBoundaryScenario| F["throw conversion failure"]
    C -->|MockCrashAfterScenario| G["_crashAfter(callsBeforeCrash)"]
    G --> H{"_crashCalls >= callsBeforeCrash?"}
    H -->|yes| I["throw conversion failure"]
    H -->|no| J["_crashCalls++ then _convert"]
```

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L30-L37), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L47-L77)

The key architectural property is that **scenario selection is orthogonal to the conversion pipeline**. The size-limit check, cancellation checks, and rendering all live downstream in `_convert`, so a nominal replay and a crash-after replay that has not yet crashed share the exact same code path — the scenario only decides *whether* and *when* that path is reached.

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L94-L130)

## The Stateful Crash-After Replay

`MockCrashAfterScenario` is the only stateful variant. The mock holds a private `_crashCalls` counter that persists across calls on the same port instance. On each `convert`, `_crashAfter` compares the counter against the configured `callsBeforeCrash`: if the threshold has been reached it throws a `conversion` failure ("backend crashed"); otherwise it increments the counter and delegates to the normal `_convert` path. This models a backend that works for a while and then dies — ideal for testing a retry loop that must recover after a transient-then-persistent fault. Because the counter is per-instance, a fresh port with the same policy starts the countdown over.

```mermaid
stateDiagram-v2
    [*] --> Running: _crashCalls = 0
    Running --> Running: convert (count < n) → _crashCalls++
    Running --> Crashed: convert (count >= n)
    Crashed --> Crashed: every later convert throws
```

Sources: [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L45-L45), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L79-L92)

## Replaying a Scenario in a Test

Selecting a scenario is a one-line change to the port's constructor. The contract test suite demonstrates the failing scenario: constructing the mock with `MockScenarioPolicy.failing()` and calling `convert` yields a `MarkdownConversionFailure` whose `kind` is `MarkdownFailureKind.conversion`, which the test asserts with `throwsA`. The same pattern applies to the other variants — swap the policy to replay a different outcome without touching the test body. The boundary-fixture suite notes that a genuine malformed-input *failure* is modeled by the corrupt-boundary policy rather than by the malformed HTML fixtures, which instead verify graceful, non-throwing conversion.

| Goal | Construction |
| --- | --- |
| Happy-path conversion | `MockMarkdownConversionPort()` |
| Immediate structured failure | `MockMarkdownConversionPort(policy: MockScenarioPolicy.failing())` |
| Malformed-input rejection | `MockMarkdownConversionPort(policy: MockScenarioPolicy.corruptBoundary())` |
| Crash after N successful calls | `MockMarkdownConversionPort(policy: MockScenarioPolicy.crashAfter(2))` |

Sources: [conversion_port_test.dart](test/conversion_port_test.dart#L58-L72), [boundary_fixtures_test.dart](test/boundary_fixtures_test.dart#L1-L8)

## Wire Serialization and Variant Helpers

Because `MockScenarioPolicy` is a generated Zorphy union, every variant carries value semantics (`==`, `hashCode`, `toString`), a `toWire`/`fromWire` pair that round-trips through a tagged map keyed by `kind`, and `copyWith`. The union also exposes extension helpers a test can lean on: `when`/`maybeWhen` for exhaustive or partial matching, `changeTo…` morphing to convert one variant into another, and `MockScenarioPolicyMockData.single`/`list` for seed-driven generation. These are inherited capabilities of the type rather than responsibilities of the mock port, but they matter when a scenario policy is persisted, logged, or generated in bulk.

Sources: [pubspec.yaml](pubspec.yaml#L28-L37), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L61-L76)

## Where to Go Next

Scenario replay is one half of the offline verification story; the other half is the contract and boundary test suites that consume these scenarios. Continue to [Contract Tests and Malformed Input Boundary Fixtures](16-contract-tests-and-malformed-input-boundary-fixtures) to see how the full test matrix pins the port's behavior, or return to [Deterministic HTML Subset Rendering in the Mock Port](14-deterministic-html-subset-rendering-in-the-mock-port) for the rendering that the nominal and not-yet-crashed scenarios exercise. For the failure kinds these scenarios surface, see [Structured Failures and Recovery Semantics](11-structured-failures-and-recovery-semantics).