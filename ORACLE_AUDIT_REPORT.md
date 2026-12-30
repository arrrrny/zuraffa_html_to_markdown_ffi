# Audit Report — zuraffa_html_to_markdown_ffi @ 4c56b130e08fdf6facb4be164231a63a4b0ce40d

Audited **44 files (read 44 / inventoried 44)**; **3,893 total lines** (`lib/`: 11 files, 1,087 lines; `test/`: 9 files incl. fixtures, 905 lines; `example/`: 6 files, 755 lines; `tool/` + `scripts/`: 4 files, 430 lines; root config/docs/CI: 14 files, 716 lines). Note: `.git/`, `.dart_tool/`, `example/.dart_tool/`, `.kimi-code/`, `.specify/`, `.zread/`, and `build/` were excluded from the source inventory.

Inventory command:
```text
find . -type f -not -path './.git/*' -not -path './.dart_tool/*' -not -path './example/.dart_tool/*' -not -path './.kimi-code/*' -not -path './.specify/*' -not -path './.zread/*' -not -path './build/*' | sort | xargs wc -l
-> 44 files, 3893 total
```

Verified against resolved pins (`.dart_tool/package_config.json` after fresh `dart pub get`):
- Dart SDK `3.14.0 (stable)` on `macos_x64`
- `zuraffa_core@8.0.0-dev.70` (pubspec range `^8.0.0-dev.58`; dependency declares `sdk: ^3.14.0`)
- `zorphy_annotation@3.11.8` (transitive)
- `ffi@2.2.0` (pubspec range `^2.1.0`)
- `zuraffa_ci@1.5.12` (pubspec range `^1.5.7`; dependency declares `sdk: ^3.14.0`; `ci.yml` pins `v1.5.7`)
- `zuraffa_mutation_gate@0.18.8` (pubspec range `^0.18.2`; `0.20.1` available but incompatible)
- `zuraffa_mutation_test@2.0.10` (pubspec range `^2.0.2`)
- `api_summary@1.3.1`, `coverage@1.16.2`, `lints@6.1.0`, `test@1.34.0`
- Legacy C ABI reference: `arrrrny/html_to_markdown_ffi` (`packages/html_to_markdown_ffi_platform/native/include/html_to_markdown.h`, `html_to_markdown_ffi_platform@1.5.0-dev.27`)
- Downstream consumer checked: `arrrrny/zuraffa_browser_core` (`lib/zuraffa_browser_core.dart:90`, `lib/src/platform/native_markdown_export_port.dart`)
- Native binary present on audit host: `~/.html_to_markdown_ffi/libhtml_to_markdown_ffi.dylib`

Excluded open issues / PRs (Phase-0 snapshot `2026-12-30T07:03:22Z`):
- Open issue `#19`: `chore(release,errors): align zuraffa_html_to_markdown_ffi from 8.0.0-dev.58 to 8.0.0-dev.68 lockstep and replace 2 bare catches in lib/src/` (covers bare catches at `lib/src/native_lifecycle.dart:64` and `lib/src/mock_markdown_conversion_port.dart:149`, plus root `pubspec.yaml` lockstep alignment; `arrrrny/zuraffa_core#572` prerequisite is now CLOSED).
- Open PR `#24`: `ci: cancel PR runs on close, daily full mutation sweep with reports` (covers `pull_request` `closed` event cancellation and moving the mutation job out of `ci.yml` into `.github/workflows/mutation.yml`).

Last completed hosted CI run on `master`:
- `success` at `fdf01b06d6624de81067ff76fa27ecfa7e9490ec` (`2026-12-26T07:06:51Z`, workflow `ci`, PR #18).
- **5 consecutive `cancelled` runs** followed (`f4c718e`, `48b0182`, `60fb73e`, `a010915`, `4c56b13` through `2026-12-28T13:32:23Z`). HEAD `4c56b13` has never been certified by hosted CI (see Gap G10).

## 1. Architectural strengths & design weaknesses (SWOT input)

### Strengths
- **Clean FFI boundary isolation**: `lib/zuraffa_html_to_markdown_ffi.dart` exports zero `dart:ffi` types; `lib/src/native_ffi_library.dart` isolates every pointer and C symbol lookup, freeing `options`, `result`, and `jsonPointer` deterministically in `finally` blocks with `NativeFinalizer` backstops (`lib/src/native_ffi_library.dart:127-160`, `232-248`).
- **Correct borrowed-pointer handling on `htm_last_error_context`**: `lib/src/native_ffi_library.dart:164-172` reads without calling `htm_free_string`, matching `html_to_markdown.h:870` ("valid until the next FFI call on this thread").
- **Single-flight, retryable lazy initialization**: `NativeLifecycle.initialize` (`lib/src/native_lifecycle.dart:48-60`) awaits `NativeBackend.load()`, coalesces concurrent callers via `_loading`, and clears `_loading` in `whenComplete` so a failed load retries cleanly (`test/conversion_port_test.dart:424-478`).
- **Pure-Dart contract tests & clean local baseline**: All 9 local gates pass on Dart 3.14.0 (`format`, `analyze --fatal-infos`, `dart test -j 2` 54/54 incl. real dylib e2e, `api_summary`, `manifest-check`, `file-length-check`, `tool/check_coverage_floor.dart` at `84.94%`, `example/` verification, `dart pub publish --dry-run` with 0 warnings).
- **Strict analyzer & API golden discipline**: `analysis_options.yaml` enables `strict-casts`, `strict-inference`, `strict-raw-types`, `document_ignores`, `unawaited_futures`, `avoid_dynamic_calls`, and `api.txt` pins the public surface (90 lines).
- **Explicit non-null `maxInputBytes` semantics**: `MarkdownConversionRequest.maxInputBytes` (`lib/src/markdown_conversion_request.dart:25`) preserves explicit values verbatim including `defaultMaxInputBytes`, allowing callers to loosen a tightly constructed port (`test/conversion_port_test.dart:369-382`).
- **Pre-cancelled `crashAfter` ordering**: `MockMarkdownConversionPort.convert` checks `context.throwIfCancelled()` at line 82 before calling `_crashAfter`, so pre-cancelled calls do not consume `_crashCalls` (probed).

### Design weaknesses
- **No input validation at contract boundaries**: Negative `maxInputBytes` (G6), negative `callsBeforeCrash` (G5), embedded NUL bytes (G3), and `NaN`/negative/corrupt coverage inputs (G2) pass straight through without failing cleanly or rejecting bad config.
- **Unportable shell & under-tested tooling**: `scripts/check_coverage.sh:80` relies on GNU `sed` BRE `\?` and breaks on macOS (G1), while `tool/check_coverage_floor.dart` misses IEEE-754 and `NaN`/negative tests (G2).
- **Hand-rolled HTML parser drifting from the native engine**: `MockMarkdownConversionPort._render` lacks attribute boundaries, case folding, attribute-bearing `<script>`/`<style>`/`<head>` skipping, heading bounds, comment/quote handling, and unclosed `<li>` emission (G4), while `doc/migration.md` over-claims parity (G12).
- **Test masks across pure-Dart, module, and shell layers**: `boundary_fixtures_test.dart` asserts `isA<String>()` on malformed HTML; `conversion_port_test.dart` skips `start`-after-`stop`, `isStarted`, `isStopped`, `port`, and cancelled `start()` (G8); no test exercises `scripts/check_coverage.sh` (G1), `libraryPath: ''` (G7), or embedded NUL (G3).
- **Release/CI drift and uncertified `master` history**: `4c56b13` updated `version` and `CHANGELOG.md` without updating `pubspec.yaml` constraints, `sdk` floor, `ci.yml`, or `example/pubspec.lock` (fold-in `#19`, G11), and 5 consecutive `cancelled` CI runs left HEAD uncertified (G10).
- **Unclean `isSupported` error contract**: `MarkdownConversionPort.isSupported` docstring promises `Err` on genuine probe failures while `NativeMarkdownConversionPort.isSupported` collapses every error to `Ok(false)` (pinned by tests; noted in G12).

## 2. Verified, high-confidence NEW gaps

### G1. `scripts/check_coverage.sh` fails with exit 2 on macOS BSD `sed` when reading `coverage-floor.txt` — High
- **Location**: `scripts/check_coverage.sh:78-82` (`normalize_floor`)
- **Defective code**:
  ```bash
  v="$(printf '%s' "$raw" |
      sed -n 's/^[[:space:]]*FLOOR_PCT[[:space:]]*=[[:space:]]*\([0-9]*\(\.[0-9]*\)\?[[:space:]]*\)$/\1/p' |
      head -1)"
  ```
- **Concrete failure scenario**: On macOS (BSD `sed`), `\?` is not supported in basic regular expressions (BRE), so it matches a literal `?` instead of an optional decimal group. `normalize_floor` outputs empty string for `FLOOR_PCT=62.20` and falls through to `return 1`. Running `bash scripts/check_coverage.sh --min "$(cat coverage-floor.txt)"` exits `2` (`check_coverage: could not read a coverage floor from --min value`) on 100% of macOS invocations. Additionally, `[0-9]*\(\.[0-9]*\)\?` allows malformed `FLOOR_PCT=` or `FLOOR_PCT=.`.
- **Mask**: no test covers `scripts/check_coverage.sh` (`test/tool/check_coverage_floor_test.dart` only exercises `tool/check_coverage_floor.dart`).
- **Single-PR fix**: Switch line 80 to POSIX ERE `sed -nE 's/^[[:space:]]*FLOOR_PCT[[:space:]]*=[[:space:]]*([0-9]+(\.[0-9]+)?)[[:space:]]*$/\1/p'` (verified to print `62.20` on macOS BSD `sed`) and add a test invoking `scripts/check_coverage.sh` floor normalization against `coverage-floor.txt`, bare numbers, and malformed `FLOOR_PCT=` / `FLOOR_PCT=.`.
- **Filed as**: `#25` (https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/25)

### G2. `tool/check_coverage_floor.dart` fails open on `NaN`/negative floors and negative `LF`/`LH`, and mis-truncates exact IEEE-754 ratios (`57/100` → `56.99%`) — High
- **Location**: `tool/check_coverage_floor.dart:31-32` (`_readFloor`), `47-51` (`_readCoverage`), `58` (`_truncate2`), `88-89` (`check`)
- **Defective code**:
  ```dart
  final value = double.tryParse(trimmed.substring('FLOOR_PCT='.length));
  if (value != null) return value;
  ...
  if (line.startsWith('LF:')) {
    total += int.tryParse(line.substring(3)) ?? 0;
  } else if (line.startsWith('LH:')) {
    covered += int.tryParse(line.substring(3)) ?? 0;
  }
  ...
  double _truncate2(double value) => (value * 100).truncate() / 100;
  ...
  final current = _truncate2(coverage.covered / coverage.total * 100);
  if (current < floor) {
  ```
- **Concrete failure scenario**: Verified via runtime probe against `tool/check_coverage_floor.dart`:
  - `FLOOR_PCT=NaN` on `1/100` returns `passed=true` (`coverage 1.00% (1/100) meets floor NaN%`) because `1.0 < double.nan` is `false`.
  - `FLOOR_PCT=-5` on `1/100` returns `passed=true`.
  - `LF:-10` / `LH:-10` against `FLOOR_PCT=80.0` returns `passed=true` (`coverage 100.00% (-10/-10) meets floor 80.00%`).
  - `57/100` against `FLOOR_PCT=57.0` returns `passed=false` (`coverage 56.99% (57/100) is below floor 57.00%`) because `57 / 100 * 100 * 100` evaluates to `5699.999999999999` in IEEE-754 before `.truncate()`.
  - `LF:abc` is silently coerced to `0` instead of failing closed as unparseable.
- **Mask**: `test/tool/check_coverage_floor_test.dart:28-105` tests only `90/100`, `80/100`, `79/100`, `2/3`, missing/empty/zero/unparseable — never `NaN`, negative values, `covered > total`, corrupt `LF:`/`LH:`, or `57/100`.
- **Single-PR fix**: Require `value != null && value.isFinite && value >= 0 && value <= 100` in `_readFloor`; fail closed on unparseable or negative `LF:`/`LH:` values and `covered > total` in `_readCoverage`; compute truncated hundredths via exact integer math `(coverage.covered * 10000 ~/ coverage.total) / 100` (eliminating `_truncate2` float drift); add regression tests for every case in `test/tool/check_coverage_floor_test.dart`.
- **Filed as**: `#26` (https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/26)

### G3. `NativeFfiLibrary.convert` silently truncates HTML at embedded NUL bytes (`\u0000`) and leaks `htmlPointer` if `optionsJsonPointer` allocation throws — High
- **Location**: `lib/src/native_ffi_library.dart:122-127` (`convert`), `lib/src/native_markdown_conversion_port.dart:114-139` (`convert`); contract: `html_to_markdown.h:2996` (`html`: null-terminated UTF-8)
- **Defective code**:
  ```dart
  final htmlPointer = html.toNativeUtf8();
  final optionsJsonPointer = '{}'.toNativeUtf8();
  _OwnedNative<HtmConversionOptions>? options;
  _OwnedNative<HtmConversionResult>? result;
  try {
  ```
- **Concrete failure scenario**: Verified via runtime probe against the installed `libhtml_to_markdown_ffi.dylib`: passing `'<p>before</p>\u0000<p>AFTER_NUL</p>'` returns `Ok` with markdown `"before\n"`, silently dropping everything after the first `\u0000` because `htm_convert` accepts a C null-terminated string (`const char *html`). Additionally, if `'{}'.toNativeUtf8()` throws on line 124 (e.g., `OutOfMemoryError`), `htmlPointer` allocated on line 123 is outside the `try ... finally` block and leaks permanently.
- **Mask**: `test/native_markdown_conversion_test.dart:159-174` only sends `'<h1>Hello</h1><p>World</p>'` through the real native library.
- **Single-PR fix**: Reject `html.contains('\u0000')` before crossing FFI — return `Err(AppFailure.boundaryViolation(..., code: 'markdown_invalid_input'))` in `NativeMarkdownConversionPort.convert` and throw `ArgumentError.value` in `NativeFfiLibrary.convert` before allocation. Move `htmlPointer` and `optionsJsonPointer` allocations inside `try` (initializing nullable pointers and freeing non-null ones in `finally`). Add unit tests for embedded NUL rejection.
- **Filed as**: `#27` (https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/27)

### G4. `MockMarkdownConversionPort._render` leaks `<script>`/`<style>`/`<head>` content, misparses attributes/headings/comments, and drops unclosed `<li>` bullets — Medium
- **Location**: `lib/src/mock_markdown_conversion_port.dart:208-290` (`_render`, `_isHeadingTag`, `_attr`)
- **Defective code**:
  ```dart
  final gt = html.indexOf('>', lt);
  ...
  if (tag == 'head' || tag == 'title' || tag == 'script' || tag == 'style') {
    inHead = true;
  } else if (tag == '/head' || tag == '/title' || tag == '/script' || tag == '/style') {
    inHead = false;
  ...
  } else if (tag.startsWith('a ') || tag == 'a') {
  ...
  } else if (tag.startsWith('img')) {
  ...
  static bool _isHeadingTag(String tag) =>
      tag.length == 2 && tag.startsWith('h') && int.tryParse(tag[1]) != null;
  static String? _attr(String tag, String name) {
    final re = RegExp('$name\\s*=\\s*"([^"]*)"');
  ```
- **Concrete failure scenario**: All 15 cases verified by runtime probe:
  - `<script type="text/javascript">secret()</script><p>ok</p>` → `'secret()\nok'` (native returns `'ok\n'`).
  - `<style type="text/css">body{}</style><p>ok</p>` → `'body{}\nok'`.
  - `<head><title>T</title><meta name="x">LEAKED</head><p>ok</p>` → `'LEAKED\nok'` (`</title>` clears `inHead` before `</head>`).
  - `<HEAD><TITLE>T</TITLE></HEAD><p>ok</p>` → `'T\nok'` (case-sensitive).
  - `<h2 class="title">Subheading</h2>` → `'# Subheading'`; `<h0>zero</h0><h9>nine</h9>` → `' zero\n######### nine'`.
  - `<p class="a">one<p class="b">two` → `'onetwo'`.
  - `<a data-href="https://evil.example">text</a>` → `'[text](https://evil.example)'` (no word boundary in `_attr`).
  - `<img data-src="evil.png" data-alt="evil">` → `'![evil](evil.png)'`.
  - `<imgfoo>hello</imgfoo>` → `'![]()hello'` (`startsWith('img')` without delimiter).
  - `<a\thref="https://example.com">tab</a>` → `'tab'` (requires literal space after `a`).
  - `<a title="1 > 0" href="https://example.com">gt</a>` → `'0" href="https://example.com">gt'`.
  - `<!-- a > b --><p>ok</p>` → `'b -->\nok'`.
  - `<ul><li>first<li>second</ul>` → `'firstsecond'` (matches `test/fixtures/malformed_unclosed.html`, which loses both bullets!).
  - `<a href="https://outer.example">outer <a href="https://inner.example">inner</a> tail</a>` → `'[outer [inner](https://inner.example) tail'`.
  - `<code>a <code>b</code> c</code>` → ``'`a `b` c'``; `'a<br/>b'` → `'ab'`.
- **Mask**: `test/boundary_fixtures_test.dart:20-28` asserts only `isA<String>()` and `contains('![a picture](pic.png)')` on `malformed_unclosed.html`, never checking the heading, link, or list bullets; `test/conversion_port_test.dart:203-273` only feeds lowercase, attribute-free, closed tags.
- **Single-PR fix**: Update `_render`, `_isHeadingTag`, and `_attr` in `lib/src/mock_markdown_conversion_port.dart` (lowercase tag name matching, delimiter checks for `head`/`title`/`script`/`style`/`p`/`div`/`br`/`li`/`a`/`img`/`code`/`h1..h6`, nested skip-tag stack/depth counter, quoted-`>`-aware tag scanning + `<!-- ... -->` comment skipping, unclosed `<li>` flush on next `<li>`/`</ul>`, link stack or close-before-open, `inCode` depth or single-backtick guard, `\b` + case-insensitive `_attr` regex, `h1`–`h6` range check, self-closing `<br/>`), and add regression assertions in `test/conversion_port_test.dart` and `test/boundary_fixtures_test.dart` (keeping `<h9x>text</h2>` → `'# text'` passing).
- **Filed as**: `#28` (https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/28)

### G5. `MockMarkdownConversionPort._crashAfter` burns `callsBeforeCrash` on failed oversized/mid-flight calls and accepts negative counts (unsound `mutation-scope.xml` exclusion) — Medium
- **Location**: `lib/src/mock_markdown_conversion_port.dart:51-56`, `108-123`; `mutation-scope.xml:39-42`
- **Defective code**:
  ```dart
  Future<Result<MarkdownConversionResult, AppFailure>> _crashAfter(
    String id,
    MarkdownConversionRequest request,
    ZfaContext context,
  ) async {
    if (_crashCalls >= callsBeforeCrash) {
      return Err(
        markdownConversionFailure(
          id: id,
          detail: 'Mock crash-after scenario: backend crashed.',
        ),
      );
    }
    _crashCalls++;
    return _convert(id, request, context);
  }
  ```
  and `mutation-scope.xml:42`:
  ```xml
  <regex pattern="_crashCalls &gt;= callsBeforeCrash" reason="equivalent mutant: the counter never exceeds the threshold, so &gt;= and == are indistinguishable" owner="arrrrny"/>
  ```
- **Concrete failure scenario**: Verified via runtime probe:
  - With `scenario: crashAfter, callsBeforeCrash: 1, maxInputBytes: 2`, call 1 (`'<p>oversized</p>'`) fails with `markdown_input_too_large` yet `_crashCalls` is already incremented to `1`; call 2 (`'a'`) immediately fails with `markdown_conversion` even though zero conversions succeeded (contradicting doc line 46: "the number of successful conversions before `crashAfter` starts failing"). Same happens for a mid-flight cancellation inside `_convert`.
  - With `callsBeforeCrash: -1`, the constructor accepts `-1`, so `_crashCalls >= callsBeforeCrash` returns `Err` while the mutated expression `_crashCalls == callsBeforeCrash` evaluates `0 == -1` (`false`) and returns `Ok` forever — proving the `mutation-scope.xml:42` equivalent-mutant claim holds only once `callsBeforeCrash >= 0` is enforced.
- **Mask**: `test/conversion_port_test.dart:155-199` tests only successful `crashAfter(2)` and default `crashAfter(0)`; no test checks negative `callsBeforeCrash` or failed calls preceding a nominal call.
- **Single-PR fix**: Validate `RangeError.checkNotNegative(callsBeforeCrash, 'callsBeforeCrash')` in `MockMarkdownConversionPort` constructor (making `mutation-scope.xml:42`'s invariant true in code), increment `_crashCalls` only when `_convert(...)` returns `Ok`, and add regression tests for negative `callsBeforeCrash` and oversized/mid-flight-cancelled calls under `crashAfter`.
- **Filed as**: `#29` (https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/29)

### G6. Negative `maxInputBytes` is accepted by `MarkdownConversionRequest`, `MockMarkdownConversionPort`, and `NativeMarkdownConversionPort` — Medium
- **Location**: `lib/src/markdown_conversion_request.dart:28`; `lib/src/mock_markdown_conversion_port.dart:51-56`, `133-143`; `lib/src/native_markdown_conversion_port.dart:83-87`, `121-131`
- **Defective code**:
  ```dart
  final effectiveLimit = request.maxInputBytes ?? maxInputBytes;
  final bytes = request.byteLength;
  if (bytes > effectiveLimit) {
    return Err(
      markdownInputTooLargeFailure(
        id: id,
        inputBytes: bytes,
        limitBytes: effectiveLimit,
      ),
    );
  }
  ```
- **Concrete failure scenario**: Verified via runtime probe on both `MockMarkdownConversionPort` and `NativeMarkdownConversionPort`: passing `maxInputBytes: -1` with `html: ''` returns `Err(BoundaryViolationFailure)` with message `'Input of 0 bytes exceeds the limit of -1 (call "n").'`, rather than rejecting the invalid negative limit configuration (`ArgumentError` at port construction, `BoundaryViolationFailure` naming invalid limit on per-call `convert()`). (`maxInputBytes: 0` on `''` returns `Ok`, which is valid.)
- **Mask**: no test passes negative `maxInputBytes`.
- **Single-PR fix**: Validate `maxInputBytes >= 0` in `MockMarkdownConversionPort` and `NativeMarkdownConversionPort` constructors (throwing `ArgumentError.value` when negative), and when a per-call `maxInputBytes` is negative in `convert()`, return `Err(AppFailure.boundaryViolation(...))` with a `/maxInputBytes` `FieldViolation` (keeping `Result`-channel discipline — never throwing from `convert()`). Add regression tests for both constructors and per-call `convert()` on both ports.
- **Filed as**: `#30` (https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/30)

### G7. `NativeFfiBackend.load` and `NativeFfiLibrary._openLibrary` disagree on `libraryPath: ''` (split-brain seam) — Medium
- **Location**: `lib/src/native_markdown_conversion_port.dart:62-68` (`NativeFfiBackend.load`) vs `lib/src/native_ffi_library.dart:191-192` (`NativeFfiLibrary._openLibrary`)
- **Defective code**:
  ```dart
  // native_markdown_conversion_port.dart:63-67
  final path = libraryPath;
  if (path != null && !await File(path).exists()) {
    throw StateError('No native markdown engine at $path.');
  }
  _libraryFor(path);
  ```
  ```dart
  // native_ffi_library.dart:191-192
  static DynamicLibrary _openLibrary(String? path) {
    if (path != null && path.isNotEmpty) return DynamicLibrary.open(path);
  ```
- **Concrete failure scenario**: Verified via runtime probe: `NativeFfiBackend(libraryPath: '').load()` throws `Bad state: No native markdown engine at .`, whereas `NativeFfiLibrary.open(path: '')` treats `''` as unset, falls through to env/cache/process/system lookup, and succeeds on this host. Because `NativeFfiBackend.load` checks `path != null` without `path.isNotEmpty`, a caller passing an empty string (e.g., from an unset shell/env variable) fails in `NativeLifecycle.initialize()` even though `_openLibrary` explicitly supports empty-as-default.
- **Mask**: `test/native_markdown_conversion_test.dart:176-185` only tests `'/nonexistent/zuraffa-markdown.so'`; no test passes `''`.
- **Single-PR fix**: Normalize `final path = (libraryPath != null && libraryPath!.isNotEmpty) ? libraryPath : null;` in `NativeFfiBackend.load()` (matching `NativeFfiLibrary._openLibrary:192` and `:198`), and add a test confirming `NativeFfiBackend(libraryPath: '')` and `NativeFfiLibrary.open(path: '')` share the same empty-string contract.
- **Filed as**: `#31` (https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/31)

### G8. `HtmlToMarkdownModule.start` ignores `context.abortFailure` and its contract tests omit lifecycle guards — Medium
- **Location**: `lib/src/html_to_markdown_module.dart:47-58` (`start`); `test/conversion_port_test.dart:481-491`
- **Defective code**:
  ```dart
  @override
  Future<Result<void, AppFailure>> start(ZfaContext context) async {
    if (_stopped) {
      return Err(
        AppFailure.policyDenied(
          message: 'HtmlToMarkdownModule cannot start after it was stopped.',
          code: 'markdown_module_stopped',
        ),
      );
    }
    _started = true;
    return const Ok<void, AppFailure>(null);
  }
  ```
- **Concrete failure scenario**: Verified via runtime probe: `module.start(ZfaContext.root(cancellation: cancelledToken))` returns `Ok(null)` and sets `isStarted = true` without honoring the cancelled/expired/over-budget `ZfaContext`. In addition, `test/conversion_port_test.dart:481-491` never asserts `isStarted`, `isStopped`, `port`, or `start()` after `stop()` (only `example/` checks `start()` after `stop()`).
- **Mask**: `test/conversion_port_test.dart:481-491` covers only `id`, `dependsOn`, happy-path `start()`, and repeated `stop()`; `example/bin/zuraffa_html_to_markdown_ffi_example.dart` is not run by `dart test` or `mutation-scope.xml`.
- **Single-PR fix**: Check `final abort = context.abortFailure; if (abort != null) return Err(abort);` at the top of `HtmlToMarkdownModule.start`, and add tests in `test/conversion_port_test.dart` covering cancelled/expired `start()`, `start()` after `stop()`, `isStarted`/`isStopped` transitions, and `port` getter.
- **Filed as**: `#32` (https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/32)

### G9. `MarkdownConversionRequest.byteLength` allocates a full UTF-8 `Uint8List` copy of oversized HTML just to count bytes — Medium
- **Location**: `lib/src/markdown_conversion_request.dart:33` (`byteLength`)
- **Defective code**:
  ```dart
  int get byteLength => utf8.encode(html).length;
  ```
- **Concrete failure scenario**: Both `MockMarkdownConversionPort._convert:134` and `NativeMarkdownConversionPort.convert:122` call `request.byteLength` on the untrusted input *before* enforcing `maxInputBytes`. On an oversized document (e.g., 50–100 MiB), `utf8.encode(html)` allocates and fills a full 50–100+ MiB `Uint8List` buffer solely to read `.length` and discard it.
- **Mask**: `test/conversion_port_test.dart:344-367` only tests a 35-byte HTML string against `maxInputBytes: 16`.
- **Single-PR fix**: Compute UTF-8 byte length with a zero-allocation UTF-16 code-unit loop (handling surrogate pairs `0xD800..0xDBFF` + `0xDC00..0xDFFF` as 4 bytes, lone surrogates as 3-byte U+FFFD replacement matching `utf8.encode`), and add unit tests pinning exact parity with `utf8.encode(s).length` for ASCII, 2-byte (`é`), 3-byte (`€`/`Ş`), 4-byte emoji (`🚀`), lone surrogates, and empty strings.
- **Filed as**: `#33` (https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/33)

### G10. Five consecutive `cancelled` CI runs on `master` leave HEAD `4c56b13` uncertified — Medium
- **Location**: `.github/workflows/ci.yml:9-11` (`concurrency`)
- **Defective code**:
  ```yaml
  concurrency:
    group: ci-${{ github.ref }}
    cancel-in-progress: true
  ```
- **Concrete failure scenario**: Every push to `master` cancels the in-flight `ci` run (including `dart`, `coverage-floor`, `api`, and the 120-minute `mutation` job). `_phase0/runs.json` confirms **5 consecutive `cancelled` runs on `master`** (`f4c718e`, `48b0182`, `60fb73e`, `a010915`, `4c56b13`); the last completed run was `success` on `fdf01b0` (`2026-12-26`). Open PR `#24` moves `mutation` out of `ci.yml` but does not change `push` `cancel-in-progress: true` on `master`.
- **Mask**: no test covers CI concurrency policy; `master` branch merges proceeded despite cancelled status.
- **Single-PR fix**: After PR `#24` merges, change `cancel-in-progress` in `.github/workflows/ci.yml` to `${{ github.event_name == 'pull_request' }}` so pushes to `master` run to completion instead of cancelling the prior merge's certification run, and confirm a green completed run on `master`.
- **Filed as**: `#34` (https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/34) — `Depends on: arrrrny/zuraffa_html_to_markdown_ffi#24[prMerged]`

### G11. Stale committed `example/pubspec.lock`, `example/pubspec.yaml` SDK/core drift, and missing `.pubignore` — Low (bundled chore)
- **Location**: `example/pubspec.yaml:6,9`; `example/pubspec.lock:50,55,61`; `.gitignore:1-14`; repo root (missing `.pubignore`)
- **Defective code**:
  - `example/pubspec.lock` is committed and pins `zuraffa_html_to_markdown_ffi: 8.0.0-dev.58`, `zuraffa_core: 8.0.0-dev.68`, `zorphy_annotation: 3.11.7` while root package is `8.0.0-dev.70` and resolves `zuraffa_core@8.0.0-dev.70` / `zorphy_annotation@3.11.8`.
  - `example/pubspec.yaml:6` declares `sdk: ^3.13.0` and line 9 declares `zuraffa_core: ^8.0.0-dev.58`, though `zuraffa_core@8.0.0-dev.70` requires `sdk: ^3.14.0`.
  - `dart pub publish --dry-run` (41 KB tarball) ships repo-internal files (`AGENTS.md`, `EXAMPLE_PLAN.md`, `PUBLISH.md`, `api.txt`, `coverage-floor.txt`, `mutation-scope.xml`, `scripts/`, `test/`, `tool/`) because no `.pubignore` exists.
- **Mask**: `dart pub publish --dry-run` reports 0 warnings even when shipping internal scripts/metadata; root `dart test` does not check `example/pubspec.lock`.
- **Single-PR fix**: After `#19` lands, bump `example/pubspec.yaml` `sdk` and `zuraffa_core` constraints to match root `pubspec.yaml`, either ignore or refresh `example/pubspec.lock` consistently, and add `.pubignore` excluding internal repo files (`AGENTS.md`, `EXAMPLE_PLAN.md`, `PUBLISH.md`, `api.txt`, `coverage-floor.txt`, `mutation-scope.xml`, `scripts/`, `tool/`).
- **Filed as**: `#35` (https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/35) — `Depends on: arrrrny/zuraffa_html_to_markdown_ffi#19[issueClosed]`

### G12. Documentation drift, false parity claim, phantom `test/native/` path, and `isSupported` doc mismatch — Low (bundled chore)
- **Location**: `README.md:1-18`; `doc/migration.md:52-56`; `test/conversion_port_test.dart:7`; `PUBLISH.md:25`; `lib/src/markdown_conversion_port.dart:25-26`
- **Defective code**:
  - `README.md:1-11`: expired promo banner ("Redeem in-app until **Dec 1, 2026**"; today is `2026-12-30`), no install snippet or usage example, and line 18 links closed v6 issue `arrrrny/zuraffa#687`.
  - `doc/migration.md:52-53`: claims `**parser behavior is unchanged** — the same HTML yields the same Markdown`, although `MarkdownConversionPort` drops both `options` and `visitor` (hardcoding `'{}'` at `lib/src/native_ffi_library.dart:124`).
  - `test/conversion_port_test.dart:7`: cites phantom path `test/native/` (actual file is `test/native_markdown_conversion_test.dart`).
  - `PUBLISH.md:25`: references `../zuraffa/scripts/update_fleet.sh` and `"Dependency constraints on zuraffa itself"` (this package depends on `zuraffa_core`, not `zuraffa` — which matches why `4c56b13` left `zuraffa_core: ^8.0.0-dev.58`).
  - `lib/src/markdown_conversion_port.dart:25-26`: claims `isSupported` returns `Err` for a probe that genuinely fails, whereas `NativeMarkdownConversionPort.isSupported:102-105` returns `Ok(false)` for every init failure (pinned by `test/native_markdown_conversion_test.dart:141-151` and `example/`).
- **Mask**: no test checks doc comments, README links, or `doc/migration.md` accuracy.
- **Single-PR fix**: Remove expired promo and add v8 install/usage snippet in `README.md`; clarify `options`/`visitor` omission in `doc/migration.md` (and `pubspec.yaml:10-11` / barrel doc); fix `test/native/` → `test/native_markdown_conversion_test.dart` in `test/conversion_port_test.dart:7`; update `PUBLISH.md:25` to note `zuraffa_core`; align `MarkdownConversionPort.isSupported` doc with the tested `Ok(false)` contract (or file a separate breaking change if `Err` is desired).
- **Filed as**: `#36` (https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/36)

### Fold-in note for existing open issue `#19` (NOT filed as a new issue)
- **Fold-in comment posted**: https://github.com/arrrrny/zuraffa_html_to_markdown_ffi/issues/19#issuecomment-8213724487
- Commit `4c56b13` (`2026-12-28`, after `#19` was opened `2026-12-27`) bumped only `pubspec.yaml:18` to `8.0.0-dev.70` and added a `CHANGELOG.md:3` entry claiming `zuraffa_core ^8.0.0-dev.70, zorphy 3.11.7, zuraffa_ci 1.5.12, mutation_gate 0.20.1, mutation_test 2.0.9`.
- Actual `pubspec.yaml` still declares `sdk: ^3.13.0`, `zuraffa_core: ^8.0.0-dev.58`, `zuraffa_ci: ^1.5.7`, `zuraffa_mutation_gate: ^0.18.2` (resolves `0.18.8`; `0.20.1` incompatible), and `zuraffa_mutation_test: ^2.0.2`. Both `zuraffa_core@8.0.0-dev.70` and `zuraffa_ci@1.5.12` require `sdk: ^3.14.0`.
- `.github/workflows/ci.yml:23` pins `zuraffa_ci v1.5.7` (also needs updating to `v1.5.12` or the lockstep tag).
- Prerequisite `arrrrny/zuraffa_core#572` is now `CLOSED`, and both bare `catch` blocks (`lib/src/native_lifecycle.dart:64`, `lib/src/mock_markdown_conversion_port.dart:149`) remain unchanged at `4c56b13`.

## 3. Not verified

- **Full mutation sweep execution**: Ran `zuraffa_mutation_test -d` (dry census: 147 planned mutations across 6 files, 0 in `markdown_conversion_port.dart` and `markdown_conversion_result.dart`), NOT the full live mutation sweep (to avoid long local runtime / mutating tracked files). Live kill-rate on HEAD `4c56b13` is unverified while CI remains cancelled.
- **Linux / Windows / iOS / Android native binary paths**: Audited and ran real `dart:ffi` e2e on `macos_x64` only (`~/.html_to_markdown_ffi/libhtml_to_markdown_ffi.dylib`). Did not verify `.so`/`.dll` resolution, Android `jniLibs`, or iOS static linking (`DynamicLibrary.process()` / `DynamicLibrary.executable()`).
- **`DynamicLibrary.executable()` fallback**: `NativeFfiLibrary._openLibrary` probes `DynamicLibrary.process()` (line 211) but not `DynamicLibrary.executable()` (unlike `html_to_markdown_ffi_platform@1.5.0-dev.27/lib/native_library.dart:198`). No host binary requiring `executable()` without `process()` was available to test.
- **Consumer compatibility with `zuraffa_browser_core`**: Read `zuraffa_browser_core/lib/src/platform/native_markdown_export_port.dart` and `pubspec.yaml` (`^8.0.0-dev.33`); did not run `zuraffa_browser_core` tests against local `8.0.0-dev.70`.
- **Rust internals of `libhtml_to_markdown_ffi.dylib`**: Verified the C ABI contract from `html_to_markdown.h` and black-box runtime probes only; Rust source was not inspected.

## 4. Disproved

- **Base-red fresh checkout (H1)**: All 9 local gates passed on Dart 3.14.0 `macos_x64` (`format`, `analyze --fatal-infos`, `dart test -j 2` 54/54, `api_summary`, `manifest-check`, `file-length-check`, `tool/check_coverage_floor.dart` 84.94% 254/299, `example/` check, `dart pub publish --dry-run` 0 warnings).
- **`htm_last_error_context()` memory leak (H4)**: `html_to_markdown.h:870` guarantees the returned `const char *` is thread-local and valid until the next FFI call; not calling `htm_free_string` is correct.
- **`_exportsEngine` wrong `NativeFunction` signature (H7)**: `DynamicLibrary.lookup` validates symbol presence only, not signature; matches `html_to_markdown_ffi_platform/lib/native_library.dart:273` and real dylib load passed.
- **`<head/>` traps `inHead = true` forever (H9)**: Probed `'<head/><p>hidden</p>'` → `'hidden'` because `tag` is `'head/'`, which misses `tag == 'head'`.
- **Pre-cancelled `crashAfter` call consumes `_crashCalls` (H11)**: Probed `crashAfter(1)` pre-cancelled then ok → `c1=CancelledFailure, c2=OK` (line 82 aborts before `_crashAfter`).
- **`NativeMarkdownConversionPort.convert` missing post-`initialize` cancel check (H15)**: `zuraffa_core@8.0.0-dev.70`'s `ZfaComputePool.run` contract (`zfa_compute_pool.dart:23-25`) requires pools to reject done contexts before calling `work` (`InlineComputePool.run:50-53` honors this); only a non-conforming custom pool runs `work`.
- **`scripts/check_coverage.sh` sibling `../zuraffa_ci` precedence is accidental (H23)**: Explicitly documented at `scripts/check_coverage.sh:41-44`.
- **`ci.yml:99` missing `--allow-local-full` (H24)**: `zuraffa_mutation_gate@0.18.8` (`lib/src/gate_command/parser.dart:33-36`) exempts hosted CI from `--allow-local-full`.

## 5. Validation run

All commands run at `HEAD 4c56b130e08fdf6facb4be164231a63a4b0ce40d` (Dart `3.14.0` stable, `macos_x64`, `~/.html_to_markdown_ffi/libhtml_to_markdown_ffi.dylib` present):

| Command | Result |
| --- | --- |
| `dart pub get` | exit 0 (resolved `zuraffa_core 8.0.0-dev.70`, `zuraffa_ci 1.5.12`, `zuraffa_mutation_gate 0.18.8`, `zuraffa_mutation_test 2.0.10`, `zorphy_annotation 3.11.8`, `ffi 2.2.0`) |
| `dart format --output=none --set-exit-if-changed .` | exit 0 (`Formatted 19 files (0 changed)`) |
| `dart analyze --fatal-infos` | exit 0 (`No issues found!`) |
| `dart test -j 2` | exit 0 (`+54: All tests passed!`, incl. real dylib e2e) |
| `dart run api_summary --check --allow-non-public-types` | exit 0 |
| `dart pub publish --dry-run` | exit 0 (`Total compressed archive size: 41 KB`, `0 warnings`) |
| `dart run zuraffa_ci:zci manifest-check --profile kernel` | exit 0 (`manifest-check[kernel]: OK`) |
| `dart run zuraffa_ci:zci file-length-check --max-lines 600` | exit 0 (`OK: all 11 file(s) within 600 lines`) |
| `dart test --coverage=coverage -j 2 -r expanded` + `coverage:format_coverage` + `dart run tool/check_coverage_floor.dart` | exit 0 (`coverage 84.94% (254/299) meets floor 62.20%`) |
| `cd example && dart format --output=none --set-exit-if-changed . && dart analyze --fatal-infos && dart run` | exit 0 (`ALL CHECKS PASSED`) |
| `dart run example/scraper_consumer.dart` | exit 0 (`# Product\nPrice: $9.99\n- Fast\n- Cheap`) |
| `bash scripts/check_coverage.sh --min "$(cat coverage-floor.txt)"` | **exit 2 (FAIL on macOS BSD `sed`)** — G1 |
| `dart run zuraffa_mutation_test -d -o <tmp>/mut-dry mutation-scope.xml` | census only (`Planned 147 mutations!`, dry run) |
| `dart --packages=.dart_tool/package_config.json <tmp>/probe.dart` & `probe2.dart` | exit 0 (probed G2, G3, G4, G5, G6, G7, G8, H9, H11, H15, H16) |
| `git status --porcelain` | empty (clean tree; `coverage/` removed after run) |

## Appendix: refutation ledger

- `H1`: Base repo gates fail on fresh checkout → `DISPROVED` — all 9 local gates passed on Dart 3.14.0 `macos_x64` (54/54 tests, 84.94% coverage).
- `H2`: `scripts/check_coverage.sh:80` handles `coverage-floor.txt` portably → `VERIFIED` (G1) — BSD `sed` BRE `\?` returns empty; script exits 2 on macOS.
- `H3`: `tool/check_coverage_floor.dart` fails closed and truncates accurately → `VERIFIED` (G2) — `NaN`/`-5`/`-10:-10` pass; `57/100` reports `56.99%`; `LF:abc` treated as 0.
- `H4`: `htm_last_error_context()` leaks memory → `DISPROVED` — `html_to_markdown.h:870` documents borrowed thread-local pointer.
- `H5`: `NativeFfiLibrary.convert` handles embedded NUL and allocation errors safely → `VERIFIED` (G3) — `\u0000` silently truncates to `"before\n"`; line 124 allocation throw leaks line 123 `htmlPointer`.
- `H6`: `NativeFfiLibrary._openLibrary` omits `DynamicLibrary.executable()` → `UNVERIFIABLE` — no host binary requiring `executable()` without `process()` available.
- `H7`: `_exportsEngine` signature mismatch breaks lookup → `DISPROVED` — `lookup` checks symbol name only; matches upstream platform pkg and passed e2e.
- `H8`: `MockMarkdownConversionPort._render`/`_attr` accurately converts HTML subset & fixtures → `VERIFIED` (G4) — 15 failing probes (script/style/head leaks, `\b`, heading bounds, unclosed `<li>`, comments/quotes, nested tags, `<br/>`).
- `H9`: `<head/>` traps `inHead = true` forever → `DISPROVED` — probed `'<head/><p>hidden</p>'` → `'hidden'`.
- `H10`: `MockMarkdownConversionPort._crashAfter` counts only successes and guards negative counts → `VERIFIED` (G5) — oversized call consumed `callsBeforeCrash: 1`; `-1` accepted (invalidates `mutation-scope.xml:42`).
- `H11`: Pre-cancelled `crashAfter` call consumes `_crashCalls` → `DISPROVED` — probed `c1=CancelledFailure, c2=OK`.
- `H12`: `maxInputBytes` rejects negative limits → `VERIFIED` (G6) — both ports reject `''` with `limit of -1`.
- `H13`: `NativeFfiBackend.load` and `NativeFfiLibrary._openLibrary` agree on `libraryPath: ''` → `VERIFIED` (G7) — backend throws `StateError`, `_openLibrary` falls through and succeeds.
- `H14`: `HtmlToMarkdownModule.start` honors `context.abortFailure` and tests cover lifecycle → `VERIFIED` (G8) — cancelled `start()` returns `Ok(null)` with `isStarted=true`; tests omit guards.
- `H15`: `NativeMarkdownConversionPort.convert` violates cancellation contract after `await initialize()` → `DISPROVED` — `ZfaComputePool.run` contract owns post-await abort check.
- `H16`: `NativeMarkdownConversionPort.isSupported` violates `MarkdownConversionPort.isSupported` doc → `VERIFIED` as doc drift (bundled in G12) — tests explicitly assert `Ok(false)`.
- `H17`: `MarkdownConversionRequest.byteLength` avoids allocating oversized buffer → `VERIFIED` (G9) — `utf8.encode(html).length` copies entire string.
- `H18`: `master` CI certifies HEAD `4c56b13` → `VERIFIED` (G10) — 5 consecutive `cancelled` runs since `fdf01b0` (`2026-12-26`).
- `H19`: `pubspec.yaml`, `CHANGELOG.md`, `example/`, and tarball hygiene match `8.0.0-dev.70` → `VERIFIED` (fold-in `#19` + G11).
- `H20`: `README.md`, `doc/migration.md`, `PUBLISH.md`, test comments match repo → `VERIFIED` (G12).
- `H21`: Bare catches at `native_lifecycle.dart:64` and `mock_markdown_conversion_port.dart:149` → `EXCLUDED` (open issue `#19`).
- `H22`: `ci.yml` PR-close cancellation and daily mutation sweep → `EXCLUDED` (open PR `#24`).
- `H23`: `scripts/check_coverage.sh` sibling `../zuraffa_ci` precedence accidental → `DISPROVED` — documented contract at lines 41-44.
- `H24`: `ci.yml:99` missing `--allow-local-full` → `DISPROVED` — hosted CI exempt per `zuraffa_mutation_gate@0.18.8` `parser.dart:33-36`.
