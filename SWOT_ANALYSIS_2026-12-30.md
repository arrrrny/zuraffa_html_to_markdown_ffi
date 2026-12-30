# SWOT Analysis — `zuraffa_html_to_markdown_ffi` @ `4c56b130e08fdf6facb4be164231a63a4b0ce40d`

**Audit date:** `2026-12-30`  
**Repository:** `arrrrny/zuraffa_html_to_markdown_ffi` (branch `master`, version `8.0.0-dev.70`)  
**Scope & inventory:** 44 / 44 inventoried files read whole (`3,893` total lines; `.git/`, `.dart_tool/`, `example/.dart_tool/`, `.kimi-code/`, `.specify/`, `.zread/`, `build/` excluded):
```text
find . -type f -not -path './.git/*' -not -path './.dart_tool/*' -not -path './example/.dart_tool/*' -not -path './.kimi-code/*' -not -path './.specify/*' -not -path './.zread/*' -not -path './build/*' | sort | xargs wc -l
-> 44 files, 3893 total
```
**Resolved dependency pins (`.dart_tool/package_config.json`):** Dart `3.14.0 (stable)` (`macos_x64`), `zuraffa_core@8.0.0-dev.70` (pubspec `^8.0.0-dev.58`), `zorphy_annotation@3.11.8`, `ffi@2.2.0`, `zuraffa_ci@1.5.12` (pubspec `^1.5.7`; `ci.yml` `v1.5.7`), `zuraffa_mutation_gate@0.18.8` (pubspec `^0.18.2`; `0.20.1` incompatible), `zuraffa_mutation_test@2.0.10`, `api_summary@1.3.1`, `coverage@1.16.2`, `lints@6.1.0`, `test@1.34.0`.  
**C ABI & consumer cross-checks:** `arrrrny/html_to_markdown_ffi` (`html_to_markdown.h`, `html_to_markdown_ffi_platform@1.5.0-dev.27`), `arrrrny/zuraffa_browser_core` (`native_markdown_export_port.dart`).  
**Last completed hosted CI run on `master`:** `success` at `fdf01b06d6624de81067ff76fa27ecfa7e9490ec` (`2026-12-26T07:06:51Z`, PR `#18`). Five subsequent runs (`f4c718e`, `48b0182`, `60fb73e`, `a010915`, `4c56b13`) were all `cancelled`.

---

## Strengths (S)

- **Clean FFI encapsulation and deterministic handle cleanup** — `lib/zuraffa_html_to_markdown_ffi.dart` exports zero `dart:ffi` symbols; `lib/src/native_ffi_library.dart:127-160,232-248` releases `options`, `result`, and `jsonPointer` in `finally` blocks backed by `NativeFinalizer`.
- **Correct borrowed error-context semantics** — `NativeFfiLibrary._lastError` (`lib/src/native_ffi_library.dart:164-172`) reads `htm_last_error_context()` without freeing it, matching `html_to_markdown.h:870` (refuted leak hypothesis H4).
- **Idempotent, single-flight, retryable lazy initialization** — `NativeLifecycle.initialize` (`lib/src/native_lifecycle.dart:48-60`) awaits `load()`, shares concurrent in-flight attempts, and clears `_loading` on failure so retries succeed (`test/conversion_port_test.dart:424-478`).
- **Green local baseline across all 9 Dart/repo gates** — `format`, `analyze --fatal-infos`, `dart test -j 2` (54/54 incl. real dylib e2e), `api_summary`, `manifest-check`, `file-length-check`, `tool/check_coverage_floor.dart` (`84.94%`, 254/299 vs `62.20%` floor), `example/` self-verification (`ALL CHECKS PASSED`), and `dart pub publish --dry-run` (0 warnings).
- **Strict analyzer & public API golden** — `analysis_options.yaml` enables `strict-casts`, `strict-inference`, `strict-raw-types`, `document_ignores`, `unawaited_futures`, `avoid_dynamic_calls`; `api.txt` pins the 90-line surface.
- **Explicit `maxInputBytes` override semantics & pre-cancelled `crashAfter` ordering** — `MarkdownConversionRequest.maxInputBytes` honors non-null values verbatim including `defaultMaxInputBytes` (`test/conversion_port_test.dart:369-382`), and pre-cancelled calls abort before `_crashCalls++` (refuted H11).

## Weaknesses (W)

- **Boundary validation gaps across runtime and tooling** — Missing checks allow negative `maxInputBytes` (`#30`), negative `callsBeforeCrash` (`#29`), embedded `\u0000` bytes before C FFI (`#27`), `NaN`/negative coverage floors and corrupt/negative `LF:`/`LH:` (`#26`), and unhonored `context.abortFailure` in `HtmlToMarkdownModule.start` (`#32`).
- **Platform-broken coverage adapter & IEEE-754 truncation bug** — `scripts/check_coverage.sh:80` exits `2` on macOS BSD `sed` (`#25`), and `tool/check_coverage_floor.dart:58,88` mis-truncates `57/100` to `56.99%` (`#26`).
- **Divergent mock HTML tokenizer** — `MockMarkdownConversionPort._render` / `_attr` leaks attribute-bearing `<script>`/`<style>` and nested `<head>` text, misses case-insensitivity and comment/quote scanning, matches `data-href`/`data-src`/`data-alt` and `<imgfoo>`, accepts `h0`/`h9`, and drops bullets on unclosed `<li>` (`#28`).
- **Split-brain empty-path handling & wasted allocation** — `NativeFfiBackend.load` throws on `libraryPath: ''` while `NativeFfiLibrary._openLibrary` falls through (`#31`); `MarkdownConversionRequest.byteLength` allocates a full UTF-8 copy before rejecting oversized input (`#33`).
- **Test masks hiding edge defects** — `boundary_fixtures_test.dart` asserts only `isA<String>()` and `<img>` on `malformed_unclosed.html` (`#28`), `conversion_port_test.dart` omits module lifecycle guards (`#32`), and zero tests cover `scripts/check_coverage.sh` (`#25`), `libraryPath: ''` (`#31`), or embedded NUL (`#27`).
- **Version, packaging, and doc drift** — Root `pubspec.yaml` lags `CHANGELOG.md:3` and `sdk: ^3.14.0` (fold-in `#19`), `example/pubspec.lock` is stale with no `.pubignore` (`#35`), and `README.md`, `doc/migration.md`, `PUBLISH.md`, `test/conversion_port_test.dart:7`, and `markdown_conversion_port.dart:25-26` carry stale/inaccurate claims (`#36`).

## Opportunities (O)

- **Close all runtime/contract defects in parallel single-PR increments** — `#27`, `#29`, `#30`, `#31`, `#32`, and `#33` touch small, isolated files with zero `api.txt` changes, lifting contract rigor without breaking `zuraffa_browser_core`.
- **Unify coverage tooling reliability** — Fixing `#25` (BSD `sed` ERE) + `#26` (fail-closed validation + integer math) ensures both macOS developer machines and Linux CI report trustworthy, identical coverage verdicts.
- **Align release automation & certify `master` continuously** — Merging PR `#24` + `#34` stops push cancellation on `master`, while closing `#19` + `#35` brings root `pubspec.yaml`, `sdk: ^3.14.0`, `ci.yml`, `example/pubspec.lock`, and `.pubignore` into lockstep.
- **Tighten mock parity & contract docs** — Fixing `#28` and `#36` makes the offline mock reliable for scraper unit tests and removes misleading "parser behavior is unchanged" expectations regarding legacy `options`/`visitor`.

## Threats (T)

- **Uncertified `master` history (5 consecutive `cancelled` runs)** — HEAD `4c56b13` and four prior merges have no completed hosted CI certification, including the live 100% mutation gate (`#34`, `Depends on: #24[prMerged]`).
- **Silent HTML data loss on embedded NUL bytes** — Untrusted scraped HTML containing `\u0000` silently truncates at the FFI boundary with `Ok` instead of failing closed (`#27`).
- **Fail-open coverage enforcement & broken macOS script** — A `NaN` or negative `FLOOR_PCT` or negative `LF`/`LH` passes `tool/check_coverage_floor.dart` (`#26`), while `scripts/check_coverage.sh` fails outright on macOS (`#25`).
- **Unsound mutation equivalent-mutant exclusion** — `mutation-scope.xml:42` claims `_crashCalls >= callsBeforeCrash` is equivalent to `==`, which breaks for negative `callsBeforeCrash` until `#29` enforces `>= 0`.
- **SDK solve conflict under Dart 3.13.x** — Both `pubspec.yaml` (fold-in `#19`) and `example/pubspec.yaml` (`#35`) declare `sdk: ^3.13.0` while `zuraffa_core@8.0.0-dev.70` and `zuraffa_ci@1.5.12` require `sdk: ^3.14.0`.
- **Unverified non-macOS native binary loading** — Linux/Windows/iOS/Android binary resolution paths and `DynamicLibrary.executable()` fallback remain unverified on this host (`not filed: no non-macOS runner or host fixture available in audit sandbox`).

---

## Gap → Issue Index

| Key | Severity | Finding (one line) | Mask | Issue / Status |
| --- | --- | --- | --- | --- |
| G1 | High | `scripts/check_coverage.sh:80` exits 2 on macOS BSD `sed` (`\?` in BRE) | No test covers `scripts/check_coverage.sh` | [#25](https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/25) (filed) |
| G2 | High | `tool/check_coverage_floor.dart` fails open on `NaN`/negative floor & negative `LF`/`LH`; `57/100` → `56.99%` | `check_coverage_floor_test.dart:28-105` omits invalid/boundary inputs | [#26](https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/26) (filed) |
| G3 | High | `NativeFfiLibrary.convert` silently truncates on `\u0000` and leaks `htmlPointer` on line 124 throw | `native_markdown_conversion_test.dart:159-174` tests only trivial HTML | [#27](https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/27) (filed) |
| G4 | Medium | `MockMarkdownConversionPort._render`/`_attr` leaks script/style/head, misparses attrs/headings/comments/unclosed `<li>` | `boundary_fixtures_test.dart:20-28` asserts only `isA<String>()` and `<img>` | [#28](https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/28) (filed) |
| G5 | Medium | `crashAfter` consumes budget on failed calls and accepts negative `callsBeforeCrash` (unsound `mutation-scope.xml:42`) | `conversion_port_test.dart:155-199` tests only nominal `crashAfter` | [#29](https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/29) (filed) |
| G6 | Medium | Negative `maxInputBytes` accepted on request and both port constructors/`convert()` | No test passes negative `maxInputBytes` | [#30](https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/30) (filed) |
| G7 | Medium | `NativeFfiBackend.load` throws on `libraryPath: ''` while `NativeFfiLibrary._openLibrary` falls through | `native_markdown_conversion_test.dart:176-185` tests only nonexistent path | [#31](https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/31) (filed) |
| G8 | Medium | `HtmlToMarkdownModule.start` ignores `context.abortFailure`; tests omit lifecycle guards | `conversion_port_test.dart:481-491` skips guards & getters | [#32](https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/32) (filed) |
| G9 | Medium | `MarkdownConversionRequest.byteLength` allocates full UTF-8 copy before rejecting oversized HTML | `conversion_port_test.dart:344-367` uses 35-byte ASCII only | [#33](https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/33) (filed) |
| G10 | Medium | 5 consecutive `cancelled` CI runs on `master` leave HEAD `4c56b13` uncertified | No test covers CI concurrency policy | [#34](https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/34) (filed, `Depends on: #24[prMerged]`) |
| G11 | Low | Stale committed `example/pubspec.lock`, `example/pubspec.yaml` SDK/core drift, missing `.pubignore` | `publish --dry-run` shows 0 warnings; root tests ignore `example/pubspec.lock` | [#35](https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/35) (filed, `Depends on: #19[issueClosed]`) |
| G12 | Low | Expired README promo, false parity claim, phantom `test/native/`, `PUBLISH.md` `zuraffa` ref, `isSupported` doc drift | No test checks docs/links/dartdoc | [#36](https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/36) (filed) |
| F1 | Low | Root `pubspec.yaml` (`sdk: ^3.13.0`, `^8.0.0-dev.58`, `^1.5.7`, `^0.18.2`, `^2.0.2`), `CHANGELOG.md:3`, `ci.yml:23` skew vs `4c56b13` | No test checks manifest vs changelog parity | [#19 comment](https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/19#issuecomment-8213724487) (fold-in) |
