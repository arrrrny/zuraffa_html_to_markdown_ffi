This page documents the static analysis and linting configuration that governs every Dart source file in `zuraffa_html_to_markdown_ffi`. The project enforces a strict, documentation-first ruleset built on the official `lints` package, augmented with project-specific rules that guarantee type safety, API discoverability, and consistent formatting. Understanding these rules is essential for any contributor — the analyzer is the first gate every pull request passes through.

Sources: [analysis_options.yaml](analysis_options.yaml#L1-L17), [pubspec.yaml](pubspec.yaml#L31-L33)

## The Configuration File

All static analysis behavior is centralized in a single file at the repository root: `analysis_options.yaml`. This file is the **single source of truth** for linting — there are no per-directory overrides, no inline `// ignore` files, and no CI-specific analysis configurations. Every Dart file in `lib/`, `test/`, and `example/` is analyzed against the same ruleset.

The configuration has three top-level sections: `include`, `analyzer`, and `linter`. The `include` directive pulls in the baseline rule set from the `lints` package (version `^6.0.0`, declared as a dev dependency in `pubspec.yaml`). The `analyzer` section configures the strictness of the type system and error severity overrides. The `linter` section adds project-specific rules on top of the baseline.

Sources: [analysis_options.yaml](analysis_options.yaml#L1-L17), [pubspec.yaml](pubspec.yaml#L31-L33)

## Baseline: The `lints` Package

The first line of `analysis_options.yaml` includes `package:lints/recommended.yaml`. This is the official Dart team's recommended rule set, which covers a broad range of correctness and style checks — from avoiding `print` in production code to preferring `const` constructors. By inheriting this baseline, the project gets a well-maintained, community-vetted foundation without having to enumerate dozens of individual rules.

The `lints` package is declared as a dev dependency at version `^6.0.0` in `pubspec.yaml`. Because it is a **dev** dependency, it is never shipped to consumers of the package — it only affects development-time analysis.

Sources: [analysis_options.yaml](analysis_options.yaml#L1-L1), [pubspec.yaml](pubspec.yaml#L31-L33)

## Strict Type System

The `analyzer` section enables two strict-mode flags that elevate type safety beyond the default Dart analyzer behavior:

| Flag | Value | Effect |
|------|-------|--------|
| `strict-casts` | `true` | Forbids implicit downcasts (e.g., assigning `Object` to `String` without an explicit `as`) |
| `strict-inference` | `true` | Requires explicit type annotations when the analyzer cannot infer a type with certainty |

These flags mean that every variable, parameter, and return type must be either explicitly declared or unambiguously inferable. The `avoid_dynamic_calls` linter rule (described below) further ensures that `dynamic`-typed values are never called with method invocations, closing the last loophole for runtime type surprises.

Sources: [analysis_options.yaml](analysis_options.yaml#L3-L6)

The `errors` subsection contains a single override: `todo: ignore`. This tells the analyzer to silently accept `// TODO:` comments without flagging them as issues. This is a deliberate choice — the project uses TODO comments as lightweight tracking markers during development, and the team does not want them to clutter the analyzer output.

Sources: [analysis_options.yaml](analysis_options.yaml#L7-L8)

## Project-Specific Linter Rules

Beyond the baseline, six additional rules are enabled in the `linter` section. Each addresses a specific quality dimension:

### Documentation Coverage

**`public_member_api_docs: true`** requires a `///` doc comment on every public class, method, field, and getter. This is the most visible rule in the codebase — every public member across all source files carries a doc comment. For example, the `MarkdownConversionPort` abstract class documents not only the class itself but also its constructor (`const MarkdownConversionPort()`), every method (`isSupported`, `convert`), and every parameter.

Sources: [analysis_options.yaml](analysis_options.yaml#L12-L12), [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L17-L43)

### Code Style Consistency

**`prefer_single_quotes: true`** enforces single quotes for all string literals. You can see this consistently across the entire codebase — from error messages in `native_lifecycle.dart` (`'Native markdown backend failed to load: $error'`) to HTML tag comparisons in the mock port (`'h1'`, `'/p'`, `'li'`).

Sources: [analysis_options.yaml](analysis_options.yaml#L13-L13), [native_lifecycle.dart](lib/src/native_lifecycle.dart#L50-L52), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L193-L243)

**`require_trailing_commas: true`** mandates trailing commas in multi-line parameter lists, argument lists, and collection literals. This rule produces cleaner diffs — adding a parameter changes one line instead of two. The `MarkdownConversionFailure` constructor and its named redirecting constructors are prime examples, with trailing commas after every parameter in multi-line form.

Sources: [analysis_options.yaml](analysis_options.yaml#L17-L17), [markdown_conversion_failure.dart](lib/src/markdown_conversion_failure.dart#L50-L58)

### Type Explicitness

**`always_declare_return_types: true`** requires every method and function to declare its return type explicitly, even when the type is `void` or could be inferred. In the mock port, every method — from the public `convert` to private helpers like `_writeChunked`, `_render`, `_isHeadingTag`, and `_attr` — declares its return type (`Future<MarkdownConversionResult>`, `Future<void>`, `Future<String>`, `bool`, `String?`).

Sources: [analysis_options.yaml](analysis_options.yaml#L14-L14), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L94-L98), [mock_markdown_conversion_port.dart](lib/src/mock_markdown_conversion_port.dart#L250-L260)

### Runtime Safety

**`avoid_dynamic_calls: true`** prohibits method invocations on `dynamic`-typed values. This prevents a class of runtime errors where a typo in a method name or an unexpected type passes the analyzer but crashes at runtime. Combined with `strict-casts` and `strict-inference`, this creates a **type-safe envelope** — the analyzer catches type errors before any code runs.

Sources: [analysis_options.yaml](analysis_options.yaml#L15-L15)

**`unawaited_futures: true`** flags any `Future` that is created but not awaited, not returned, and not explicitly marked with `unawaited()`. This rule prevents silent fire-and-forget patterns that can hide errors. The test suite demonstrates the correct pattern: in `conversion_port_test.dart`, a delayed cancellation is explicitly wrapped in `unawaited()` to signal intent.

Sources: [analysis_options.yaml](analysis_options.yaml#L16-L16), [conversion_port_test.dart](test/conversion_port_test.dart#L97-L101)

## How the Rules Manifest in Source Code

The following diagram illustrates how the linting rules form a layered quality gate, from the baseline package through project-specific additions to the strict type system:

```mermaid
flowchart TD
    A["lints/recommended.yaml<br/>(baseline rules)"] --> B["analysis_options.yaml"]
    B --> C["analyzer: strict-casts + strict-inference"]
    B --> D["linter: 6 project rules"]
    C --> E["Type Safety Envelope"]
    D --> E
    D --> F["Documentation Coverage<br/>public_member_api_docs"]
    D --> G["Style Consistency<br/>prefer_single_quotes<br/>require_trailing_commas"]
    D --> H["Explicitness<br/>always_declare_return_types"]
    D --> I["Runtime Safety<br/>avoid_dynamic_calls<br/>unawaited_futures"]
    E --> J["dart analyze passes"]
    F --> J
    G --> J
    H --> J
    I --> J
```

The table below summarizes each rule, its category, and a concrete example from the codebase:

| Rule | Category | Example in Codebase |
|------|----------|-------------------|
| `public_member_api_docs` | Documentation | Every public method in `MarkdownConversionPort` has `///` docs |
| `prefer_single_quotes` | Style | `'Native markdown backend failed to load: $error'` |
| `always_declare_return_types` | Explicitness | `Future<MarkdownConversionResult> convert(...)` |
| `avoid_dynamic_calls` | Safety | No `dynamic` method calls anywhere in `lib/` |
| `unawaited_futures` | Safety | `unawaited(Future<void>.delayed(...))` in tests |
| `require_trailing_commas` | Style | Multi-line constructor params end with `,` |

Sources: [analysis_options.yaml](analysis_options.yaml#L10-L17), [markdown_conversion_port.dart](lib/src/markdown_conversion_port.dart#L37-L42), [conversion_port_test.dart](test/conversion_port_test.dart#L97-L101)

## Inline Ignores

When a specific line must deviate from a rule, the project uses Dart's inline `// ignore:` comment rather than disabling the rule globally. The canonical example is in `example/scraper_consumer.dart`, where `print` is used for demonstration output and is explicitly suppressed with `// ignore: avoid_print` on the line above.

Sources: [scraper_consumer.dart](example/scraper_consumer.dart#L32-L33)

This approach keeps the global ruleset strict while allowing surgical, self-documenting exceptions. An inline ignore is always visible in code review and is scoped to a single line — it can never accidentally suppress a rule for an entire file.

## Running the Analyzer

To verify that your code passes all linting rules, run the Dart analyzer from the repository root:

```sh
dart analyze
```

This command checks all Dart files under `lib/`, `test/`, and `example/` against the rules defined in `analysis_options.yaml`. A clean run produces no output and exits with code 0. Any violation is reported with the file path, line number, rule name, and a descriptive message.

Because the `lints` package is a dev dependency, the analyzer configuration is available immediately after `dart pub get` — no additional setup is required.

Sources: [pubspec.yaml](pubspec.yaml#L31-L33), [analysis_options.yaml](analysis_options.yaml#L1-L17)

## Relationship to Test Verification

Linting and testing are complementary quality gates. The static analyzer enforces **structural** correctness — types, documentation, style — while the test suite (documented in [Contract Tests and Malformed Input Boundary Fixtures](16-contract-tests-and-malformed-input-boundary-fixtures)) enforces **behavioral** correctness. A pull request must pass both: `dart analyze` for structure and `dart test` for behavior. Neither substitutes for the other — a file can be perfectly linted yet functionally broken, or functionally correct yet violating documentation rules.

Sources: [analysis_options.yaml](analysis_options.yaml#L1-L17), [conversion_port_test.dart](test/conversion_port_test.dart#L1-L15)

## Where to Go Next

Now that you understand the static analysis standards, explore how the codebase verifies runtime behavior:

- **[Contract Tests and Malformed Input Boundary Fixtures](16-contract-tests-and-malformed-input-boundary-fixtures)** — the behavioral counterpart to linting, covering cancellation, size limits, malformed HTML, and the mock port contract.
- **[Deterministic HTML Subset Rendering in the Mock Port](14-deterministic-html-subset-rendering-in-the-mock-port)** — see how the mock port's implementation adheres to every linting rule while providing offline test capability.
- **[The MarkdownConversionPort Contract](7-the-markdownconversionport-contract)** — the primary interface whose documentation and type signatures are shaped by the `public_member_api_docs` and `always_declare_return_types` rules.