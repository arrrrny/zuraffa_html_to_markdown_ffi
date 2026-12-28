# zuraffa_html_to_markdown_ffi Example

Pub.dev-compliant, offline, self-verifying runnable example for
`zuraffa_html_to_markdown_ffi`. It exercises **13 / 13** primary public symbols
on `package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart`.

## Run

```bash
cd example
dart pub get
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart run

# Legacy scraper consumer snippet (preserved):
cd ..
dart run example/scraper_consumer.dart
```

## Feature × Public Surface × Assertion Matrix

| ID | Feature Area | Public Surface | Core Assertions | Status |
| -- | ------------ | -------------- | --------------- | ------ |
| REQ-01 | Request & Result Models | `MarkdownConversionRequest`, `MarkdownConversionResult` | `defaultMaxInputBytes == 10485760`, UTF-8 `byteLength`, empty input `0`, optional `id`/`metadata` | PASS |
| REQ-02 | Mock Port Nominal, Delay & Size Limits | `MarkdownConversionPort`, `MockMarkdownConversionPort`, `MockMarkdownScenario` | `isSupported`, nominal HTML→Markdown, constructor & per-call `maxInputBytes` overrides, pre-cancelled & mid-flight cancellation | PASS |
| REQ-03 | Mock Error/Crash/Corrupt Scenarios | `MockMarkdownScenario`, `MockMarkdownConversionPort` | All 4 enum values covered; `failing`, `corruptBoundary`, `crashAfter(2)`, and `crashAfter(0)` return typed `Err(AppFailure)` | PASS |
| REQ-04 | Native Backend Lifecycle & Aliases | `NativeBackend`, `NativeLifecycle`, `NativeFfiBackend`, `NativeConversionInput`, `NativeConversionOutput` | Record round-trips, lazy/idempotent/concurrent `initialize()`, throwing backend error mapping, nonexistent `libraryPath` probe | PASS |
| REQ-05 | Native & Unavailable Ports | `NativeMarkdownConversionPort`, `UnavailableMarkdownConversionPort` | `isSupported == Ok(false)`, cancellation precedence, oversize rejection, failing lifecycle mapping, `libraryPath: null` safety | PASS |
| REQ-06 | Module Lifecycle & Pub.dev Example | `HtmlToMarkdownModule`, `example/pubspec.yaml` | `id`, `dependsOn`, `port`, `start`/`stop`/restart refusal, unavailable port module start, pub.dev example scaffold | PASS |

## Known Gaps & Workarounds

None.
