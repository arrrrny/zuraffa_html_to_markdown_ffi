---
schema_version: 1
repo: arrrrny/zuraffa_html_to_markdown_ffi
layout: single-dart
primary_package: zuraffa_html_to_markdown_ffi@8.0.0-dev.58
generated_from_commit: fdf01b0
existing_example_status: non-pubdev
packages:
  - name: zuraffa_html_to_markdown_ffi
    path: .
    kind: dart
    example_dir: example
    entrypoint: example/bin/zuraffa_html_to_markdown_ffi_example.dart
total_requirements: 6
---

# Example Plan — zuraffa_html_to_markdown_ffi

## 1. Package Mission, Ecosystem Role & Repo Rules

- **Mission**: Zuraffa-owned v8 HTML-to-Markdown conversion port offering a typed, mockable contract with cooperative cancellation, input size limits, lazy native-binary lifecycle management, structured `AppFailure` error mapping, and a pure-Dart mock (`MockMarkdownConversionPort`) — replacing legacy `html_to_markdown_ffi` for the scraper engine.
- **Ecosystem role**: Single pure-Dart package built on `zuraffa_core` (v8 kernel, `^8.0.0-dev.58`). Tracks `arrrrny/zuraffa#687`.
- **Package & barrel inventory**:
  - `zuraffa_html_to_markdown_ffi` (`.`) — barrel `zuraffa_html_to_markdown_ffi.dart` (13 primary symbols, 0 Zorphy companions).
  - No CLI executables (`bin/` is empty). No Zorphy-generated `*.zorphy.dart` files exist in this repository.
  - Has committed `api.txt` golden (90 lines) pinning the exact public surface.
- **Mandatory repo rules** (from `AGENTS.md` and `~/.agents/AGENTS.md`):
  - Keep `api.txt` intact and match exact constructor/method signatures.
  - Typed `Result<T, AppFailure>` boundaries only; never throw raw FFI/native errors across `MarkdownConversionPort`.
  - Test concurrency cap: `dart test -j 2`.
  - Spelling rule: GitHub owner is `arrrrny` (exactly four `r`s).

## 2. Current Example Audit & Pub.dev Compliance Gap

The existing `example/` directory contains **only 1 42-line script (`example/scraper_consumer.dart`)**, with **NO `example/pubspec.yaml`** and **NO `example/README.md`** — it is non-pub.dev-compliant and covers only 2 of 13 primary symbols (`MarkdownConversionPort`, `MockMarkdownConversionPort`).

| Check | Current State | Required Target | Gap? |
| ----- | ------------- | --------------- | ---- |
| Example directory location | `example/` exists at repo root (correct location for `single-dart`), containing only `scraper_consumer.dart` | Self-contained pub.dev-discoverable `example/` package | Yes |
| `example/pubspec.yaml` | **Missing** (non-pubdev) | `publish_to: none` + `path: ../` dependency to `zuraffa_html_to_markdown_ffi` | Yes |
| `example/README.md` | **Missing** (non-pubdev) | Full feature x surface x assertion table + run commands | Yes |
| Entrypoint (`bin/<pkg>_example.dart`) | Only 1 42-line file (`example/scraper_consumer.dart`); does not assert or exit non-zero on failure | Self-verifying `example/bin/zuraffa_html_to_markdown_ffi_example.dart` (keep `scraper_consumer.dart` working) | Yes |
| Headless verification test | Not applicable (pure-Dart package) | Runnable offline `dart run` exiting 0 with `ALL CHECKS PASSED` | Yes |
| Primary API coverage | 2 / 13 primary symbols covered (`MarkdownConversionPort`, `MockMarkdownConversionPort`) | 100% (13 / 13) of primary symbols | Yes |

### Already Covered vs Missing

- **Already covered** (2 primary symbols in `example/scraper_consumer.dart`): `MarkdownConversionPort`, `MockMarkdownConversionPort` (nominal conversion only, no assertions, no cancellation/size-limit/error verification).
- **Missing** (11 primary symbols): `HtmlToMarkdownModule`, `MarkdownConversionRequest`, `MarkdownConversionResult`, `MockMarkdownScenario`, `NativeBackend`, `NativeLifecycle`, `NativeConversionInput`, `NativeConversionOutput`, `NativeFfiBackend`, `NativeMarkdownConversionPort`, `UnavailableMarkdownConversionPort`.

## 3. Execution & Verification Harness

```bash
cd example
# 1. Resolve local path dependencies
dart pub get

# 2. Format & strict analysis
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos

# 3. Run self-verifying example (offline)
dart run

# 4. Also verify legacy scraper consumer snippet stays green
cd ..
dart run example/scraper_consumer.dart
```

- **Code generation**: Not required (`0` `.zorphy.dart` files in this repository).
- **Exit-code & output contract**: Prints `[PASS] REQ-XX: <title>` for each requirement, `[WORKAROUND arrrrny/zuraffa_html_to_markdown_ffi#N]` or `[BLOCKED arrrrny/zuraffa_html_to_markdown_ffi#N]` if an issue was filed, and ends with `ALL CHECKS PASSED` (exit 0). Any unexpected assertion failure exits non-zero.
- **Offline determinism strategy**: Use `MockMarkdownConversionPort` across every `MockMarkdownScenario` (`nominal`, `failing`, `crashAfter`, `corruptBoundary`), a fake in-memory `NativeBackend` for `NativeLifecycle` and `NativeMarkdownConversionPort`, a nonexistent `libraryPath` probe for `NativeFfiBackend` error mapping, and `UnavailableMarkdownConversionPort` for platforms without native binaries. Zero external binaries, filesystem fixtures, or network calls required.

## 4. Exhaustive Requirements Matrix

| ID | Package / Barrel | Feature Area | Public Surface | Core Assertions | Status |
| -- | ---------------- | ------------ | -------------- | --------------- | ------ |
| REQ-01 | `zuraffa_html_to_markdown_ffi` / `zuraffa_html_to_markdown_ffi.dart` | Request & Result Models | `MarkdownConversionRequest`, `MarkdownConversionResult` | `defaultMaxInputBytes` (10 MiB), `byteLength`, optional `id`/`metadata` | PENDING |
| REQ-02 | `zuraffa_html_to_markdown_ffi` / `zuraffa_html_to_markdown_ffi.dart` | Mock Port Nominal, Delay & Size Limits | `MarkdownConversionPort`, `MockMarkdownConversionPort`, `MockMarkdownScenario` | Nominal HTML-to-Markdown, oversize rejection, `chunkDelay` + cancellation | PENDING |
| REQ-03 | `zuraffa_html_to_markdown_ffi` / `zuraffa_html_to_markdown_ffi.dart` | Mock Error/Crash/Corrupt Scenarios | `MockMarkdownScenario`, `MockMarkdownConversionPort` | `failing`, `crashAfter` (`callsBeforeCrash`), `corruptBoundary` return `Err(AppFailure)` | PENDING |
| REQ-04 | `zuraffa_html_to_markdown_ffi` / `zuraffa_html_to_markdown_ffi.dart` | Native Backend Lifecycle & Aliases | `NativeBackend`, `NativeLifecycle`, `NativeFfiBackend`, `NativeConversionInput`, `NativeConversionOutput` | Lazy idempotent `initialize()`, backend failure mapping, record typedef shapes | PENDING |
| REQ-05 | `zuraffa_html_to_markdown_ffi` / `zuraffa_html_to_markdown_ffi.dart` | Native & Unavailable Ports | `NativeMarkdownConversionPort`, `UnavailableMarkdownConversionPort` | `isSupported`, fallback/error mapping with missing library path, unavailable port returns `Err` | PENDING |
| REQ-06 | `zuraffa_html_to_markdown_ffi` / `zuraffa_html_to_markdown_ffi.dart` | Module Lifecycle & Pub.dev Example | `HtmlToMarkdownModule`, `example/pubspec.yaml`, `example/README.md` | `start`/`stop`, `configure`/`registerDescriptors`, pub.dev example scaffold | PENDING |

### REQ-01: Request & Result Models

- **Package & Barrel(s)**: `zuraffa_html_to_markdown_ffi` — `package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart`
- **Target Example File(s)**: `example/bin/zuraffa_html_to_markdown_ffi_example.dart`
- **Public Surface Covered**: `MarkdownConversionRequest`, `MarkdownConversionResult`
- **Scenario to Implement**: Construct `MarkdownConversionRequest` with ASCII and multi-byte UTF-8 HTML strings (with default and explicit `maxInputBytes`), inspect `defaultMaxInputBytes` and `byteLength`, and construct `MarkdownConversionResult` both with and without optional `id`/`metadata`.
- **Assertions Required**:
  - `MarkdownConversionRequest.defaultMaxInputBytes == 10485760`.
  - `byteLength` reports UTF-8 byte length (strictly greater than `.length` for multi-byte characters).
  - `MarkdownConversionResult` preserves `id`, `markdown`, and `metadata` accurately.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Check whether `byteLength` measures UTF-8 bytes or incorrectly uses UTF-16 `html.length`.
  - Verify empty HTML string produces `byteLength == 0`.

### REQ-02: `MarkdownConversionPort` & `MockMarkdownConversionPort` Nominal/Delay/Size Limits

- **Package & Barrel(s)**: `zuraffa_html_to_markdown_ffi` — `package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart`
- **Target Example File(s)**: `example/bin/zuraffa_html_to_markdown_ffi_example.dart`, `example/scraper_consumer.dart`
- **Public Surface Covered**: `MarkdownConversionPort`, `MockMarkdownConversionPort`, `MockMarkdownScenario` (`nominal`)
- **Scenario to Implement**: Convert realistic HTML (`<h1>`, `<p>`, `<b>`, `<ul>`) using `MockMarkdownConversionPort(scenario: MockMarkdownScenario.nominal)`, check `isSupported(context)`, enforce a tight `maxInputBytes` limit to trigger rejection, and test cooperative cancellation with `chunkDelay` + cancelled `ZfaContext`.
- **Assertions Required**:
  - `isSupported(context)` returns `Ok(true)`.
  - Nominal conversion returns `Ok(MarkdownConversionResult)` with expected `id` and non-empty Markdown.
  - Input exceeding `maxInputBytes` returns `Err(AppFailure)` instead of truncating or throwing.
  - Pre-cancelled `ZfaContext` returns `Err(CancelledFailure)` promptly.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Probe per-call `maxInputBytes` overriding constructor `maxInputBytes`.
  - Probe cancellation mid-`chunkDelay` to ensure it aborts without waiting out the full delay.

### REQ-03: `MockMarkdownScenario` Failure, Crash & Corrupt-Boundary Mapping

- **Package & Barrel(s)**: `zuraffa_html_to_markdown_ffi` — `package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart`
- **Target Example File(s)**: `example/bin/zuraffa_html_to_markdown_ffi_example.dart`
- **Public Surface Covered**: `MockMarkdownScenario` (`failing`, `crashAfter`, `corruptBoundary`), `MockMarkdownConversionPort`
- **Scenario to Implement**: Instantiate `MockMarkdownConversionPort` for every non-nominal `MockMarkdownScenario`: `failing`, `crashAfter` with `callsBeforeCrash: 2` (assert first 2 succeed and call 3 fails), and `corruptBoundary`.
- **Assertions Required**:
  - All `MockMarkdownScenario.values` are exercised (`nominal`, `failing`, `crashAfter`, `corruptBoundary`).
  - `failing` and `corruptBoundary` return `Err(AppFailure)` without throwing.
  - `crashAfter(callsBeforeCrash: 2)` returns `Ok` twice and `Err(AppFailure)` on the 3rd invocation.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Check whether `crashAfter` with `callsBeforeCrash: 0` fails immediately on call 1.
  - Verify `corruptBoundary` produces a boundary-appropriate `AppFailure` subtype/code.

### REQ-04: `NativeLifecycle`, `NativeBackend`, `NativeFfiBackend` & Record Aliases

- **Package & Barrel(s)**: `zuraffa_html_to_markdown_ffi` — `package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart`
- **Target Example File(s)**: `example/bin/zuraffa_html_to_markdown_ffi_example.dart`
- **Public Surface Covered**: `NativeBackend`, `NativeLifecycle`, `NativeFfiBackend`, `NativeConversionInput`, `NativeConversionOutput`
- **Scenario to Implement**: Implement a fake `NativeBackend` tracking `load()` call counts and verify `NativeLifecycle` initializes lazily and idempotently (calling `initialize()` twice loads once), test a throwing fake `NativeBackend` to confirm `Err(AppFailure)` mapping, construct `NativeFfiBackend(libraryPath: '/nonexistent/libhtml2md.so')` and probe `load()` error handling, and construct values of `NativeConversionInput` and `NativeConversionOutput` record typedefs.
- **Assertions Required**:
  - `NativeLifecycle.isInitialized` starts `false`, transitions to `true` after successful `initialize()`, and does not reload on a second call.
  - Throwing `NativeBackend.load()` yields `Err(AppFailure)` and leaves `isInitialized == false`.
  - `NativeFfiBackend.libraryPath` matches the injected path.
  - `NativeConversionInput` and `NativeConversionOutput` record fields compile and round-trip cleanly.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Verify concurrent `initialize()` calls do not trigger duplicate `load()` invocations.
  - Confirm `NativeFfiBackend.load()` failure with a nonexistent path converts cleanly through `NativeLifecycle` without leaking raw exceptions.

### REQ-05: `NativeMarkdownConversionPort` & `UnavailableMarkdownConversionPort`

- **Package & Barrel(s)**: `zuraffa_html_to_markdown_ffi` — `package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart`
- **Target Example File(s)**: `example/bin/zuraffa_html_to_markdown_ffi_example.dart`
- **Public Surface Covered**: `NativeMarkdownConversionPort`, `UnavailableMarkdownConversionPort`
- **Scenario to Implement**: Exercise `UnavailableMarkdownConversionPort` (`isSupported` and `convert`), and construct `NativeMarkdownConversionPort` with a fake failing `NativeLifecycle` + nonexistent `libraryPath` + explicit `maxInputBytes` to verify both `isSupported` and `convert` return typed `AppFailure` (never throwing) and enforce size/cancellation guards.
- **Assertions Required**:
  - `UnavailableMarkdownConversionPort.isSupported(context)` returns `Ok(false)` (or typed unsupported result — assert actual contract without throwing) and `convert(...)` returns `Err(AppFailure)`.
  - `NativeMarkdownConversionPort` exposes `libraryPath` and `maxInputBytes`, rejects oversize input and cancelled contexts as `Err(AppFailure)`, and maps native initialization failure cleanly.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Verify `NativeMarkdownConversionPort` with `libraryPath: null` handles missing native library gracefully instead of crashing the Dart VM.
  - Verify `computePool` parameter accepts default `InlineComputePool()` cleanly.

### REQ-06: `HtmlToMarkdownModule` Lifecycle & Pub.dev Example Package

- **Package & Barrel(s)**: `zuraffa_html_to_markdown_ffi` — `package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart`
- **Target Example File(s)**: `example/pubspec.yaml`, `example/README.md`, `example/bin/zuraffa_html_to_markdown_ffi_example.dart`
- **Public Surface Covered**: `HtmlToMarkdownModule` (plus pub.dev compliance for `example/`)
- **Scenario to Implement**: Create `example/pubspec.yaml` (`publish_to: none`, `path: ../`, `zuraffa_core`) and `example/README.md`; instantiate `HtmlToMarkdownModule(port: MockMarkdownConversionPort())`, verify `id`, `dependsOn`, `port`, `isStarted`/`isStopped`, call `registerDescriptors` and `configure` with real/stub bootstrap hooks where accessible, call `start(context)` and `stop()`, and retain `example/scraper_consumer.dart` runnable.
- **Assertions Required**:
  - `HtmlToMarkdownModule` reports expected `id`, exposes the injected `port`, transitions `isStarted`/`isStopped` accurately across `start(context)` -> `stop()`.
  - `example/pubspec.yaml` has `publish_to: none` and `path: ../`.
  - `dart run` in `example/` prints `[PASS] REQ-01` through `[PASS] REQ-06` and ends with `ALL CHECKS PASSED`.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Check whether `HtmlToMarkdownModule.start(context)` fails gracefully if its injected `port` is `UnavailableMarkdownConversionPort`.
  - Verify `dart pub publish --dry-run` recognizes the new `example/` layout cleanly.

## 5. Public API Coverage Accounting

| Package | Barrel | Total Symbols | Primary Symbols | Zorphy Companions (Parents) | Covered by REQs | Unaccounted |
| ------- | ------ | ------------- | --------------- | --------------------------- | --------------- | ----------- |
| `zuraffa_html_to_markdown_ffi` | `zuraffa_html_to_markdown_ffi.dart` | 13 | 13 | 0 (0) | `REQ-01..REQ-06` | `0` |

## 6. Gap & Workaround Log

Appended in real time by `package-example-build` whenever a real package or ecosystem misfire is discovered and filed via `/oracle-create-issue`.

| Req ID | Owning Repo | Misfire Summary | Issue (`/oracle-create-issue`) | Workaround / Status |
| ------ | ----------- | --------------- | ------------------------------ | ------------------- |
