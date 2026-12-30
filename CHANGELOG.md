## 8.0.0-dev.72 - 2026-12-30

Release 8.0.0-dev.72: core/codegen 8.0.0-dev.72, zorphy 3.11.8, zuraffa_ci 1.5.13, mutation_test 2.0.11, mutation_gate 0.20.2

## 8.0.0-dev.70 - 2026-12-28

Mono-version alignment to 8.0.0-dev.70 (zuraffa_core ^8.0.0-dev.70, zorphy 3.11.7, zuraffa_ci 1.5.12, mutation_gate 0.20.1, mutation_test 2.0.9).

## 8.0.0-dev.58 - 2026-12-21

### Changed
- Mono-version alignment to 8.0.0-dev.58: fleet deps and mutation toolchain floors move together.

## 8.0.0-dev.33

- Migrate to the Zuraffa v8 kernel: depend on `zuraffa_core ^8.0.0-dev.33`
  instead of `zuraffa`, and raise the SDK floor to `^3.13.0`.
- Replace the v7 `CancelToken` with `ZfaContext`: cancellation, deadlines and
  cost budgets are enforced through the context.
- Port methods now return `Result<T, AppFailure>` and never throw for a
  conversion failure: `isSupported(ZfaContext)` and
  `convert({id, html, maxInputBytes, context})`.
- Map failures onto the v8 taxonomy: `CancelledFailure`, `TimeoutFailure`,
  `BoundaryViolationFailure` (`markdown_input_too_large`) and
  `UnexpectedFailure` (`markdown_conversion`, `markdown_native_unavailable`).
- Add `HtmlToMarkdownModule implements ZfaModule` with constructor-injected
  ports and an idempotent `stop()`.
- Replace the `MockScenarioPolicy` dependency with the local
  `MockMarkdownScenario` enum.
- `NativeLifecycle.initialize()` returns `Result<void, AppFailure>`.
- Add the package `LICENSE` and this changelog so the package is
  publish-ready.
