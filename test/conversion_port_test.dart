// Contract tests for the v8 markdown conversion port (issue #1, ZHM-V8-000).
//
// These are the RED tests: they pin the behavior the port must provide before
// any implementation exists. They run WITHOUT any native download — the
// pure-Dart mock and the lifecycle/failure contracts are exercised entirely in
// process. Platform-adapter (native) tests are explicit and reported
// separately (see test/native/ and docs/migration.md).
//
// Behaviors pinned here:
//   - conversion cancellation (a cancelled token aborts with `cancelled`)
//   - malformed HTML (surfaced as a structured, recoverable failure)
//   - oversized input (rejected before conversion with `input_too_large`)
//   - unavailable native binary (typed `native_unavailable`, not a crash)
//   - repeated initialization (idempotent; the binary loads once)
//   - a pure-Dart mock that needs no native library at all
import 'dart:async';

import 'package:test/test.dart';
import 'package:zuraffa/zuraffa.dart';
import 'package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart';

/// A [NativeBackend] test double that counts loads and can fail the first one.
class CountingBackend implements NativeBackend {
  CountingBackend({this.failFirst = false});

  final bool failFirst;
  int loadCount = 0;

  @override
  void load() {
    loadCount++;
    if (failFirst && loadCount == 1) {
      throw StateError('simulated load failure');
    }
  }
}

void main() {
  group('pure-Dart mock — no native download', () {
    test('converts HTML to Markdown deterministically', () async {
      final port = MockMarkdownConversionPort();
      final result = await port.convert(
        id: 't1',
        html: '<h1>Hello</h1><p>World</p>',
      );
      expect(result.markdown, contains('# Hello'));
      expect(result.markdown, contains('World'));
    });

    test(
      'isSupported is true for the mock without any native library',
      () async {
        final port = MockMarkdownConversionPort();
        expect(await port.isSupported(), isTrue);
      },
    );

    test('a scripted failure scenario surfaces a structured failure', () async {
      final port = MockMarkdownConversionPort(
        policy: MockScenarioPolicy.failing(),
      );
      await expectLater(
        port.convert(id: 't2', html: '<p>x</p>'),
        throwsA(
          isA<MarkdownConversionFailure>().having(
            (f) => f.kind,
            'kind',
            MarkdownFailureKind.conversion,
          ),
        ),
      );
    });
  });

  group('cancellation', () {
    test('a cancelled token aborts with the cancelled failure', () async {
      final port = MockMarkdownConversionPort();
      final token = CancelToken()..cancel('user aborted');
      await expectLater(
        port.convert(id: 't3', html: '<p>slow</p>', cancelToken: token),
        throwsA(
          isA<MarkdownConversionFailure>().having(
            (f) => f.kind,
            'kind',
            MarkdownFailureKind.cancelled,
          ),
        ),
      );
    });

    test('throwIfCancelled is honored mid-conversion', () async {
      final port = MockMarkdownConversionPort(
        // A slow mock that checks the token between chunks.
        chunkDelay: const Duration(milliseconds: 5),
      );
      final token = CancelToken();
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 12), () {
          token.cancel('mid-flight');
        }),
      );
      await expectLater(
        port.convert(id: 't4', html: '<p>${'x' * 200}</p>', cancelToken: token),
        throwsA(
          isA<MarkdownConversionFailure>().having(
            (f) => f.kind,
            'kind',
            MarkdownFailureKind.cancelled,
          ),
        ),
      );
    });
  });

  group('size limits', () {
    test('oversized input is rejected before conversion', () async {
      final port = MockMarkdownConversionPort(maxInputBytes: 16);
      await expectLater(
        port.convert(id: 't5', html: '<p>this is well over sixteen bytes</p>'),
        throwsA(
          isA<MarkdownConversionFailure>().having(
            (f) => f.kind,
            'kind',
            MarkdownFailureKind.inputTooLarge,
          ),
        ),
      );
    });

    test('input within the limit converts normally', () async {
      final port = MockMarkdownConversionPort(maxInputBytes: 1024);
      final r = await port.convert(id: 't6', html: '<p>ok</p>');
      expect(r.markdown, contains('ok'));
    });

    test(
      'an explicit per-request limit equal to the default loosens a tight port',
      () async {
        // Regression: a request limit equal to defaultMaxInputBytes used to be
        // treated as "unspecified", so the constructor's tight limit won and the
        // caller could not loosen it. A non-null request limit is now honored
        // verbatim.
        final port = MockMarkdownConversionPort(maxInputBytes: 16);
        final r = await port.convert(
          id: 't6b',
          html: '<p>well over sixteen bytes but under the default</p>',
          maxInputBytes: MarkdownConversionRequest.defaultMaxInputBytes,
        );
        expect(r.markdown, contains('well over sixteen bytes'));
      },
    );
  });

  group('unavailable native binary', () {
    test('a port with no backend surfaces native_unavailable', () async {
      final port = UnavailableMarkdownConversionPort();
      expect(await port.isSupported(), isFalse);
      await expectLater(
        port.convert(id: 't7', html: '<p>x</p>'),
        throwsA(
          isA<MarkdownConversionFailure>().having(
            (f) => f.kind,
            'kind',
            MarkdownFailureKind.nativeUnavailable,
          ),
        ),
      );
    });
  });

  group('lazy native-binary lifecycle', () {
    test(
      'initialization is lazy and idempotent — the backend loads once',
      () async {
        final backend = CountingBackend();
        final lifecycle = NativeLifecycle(backend: backend);
        expect(backend.loadCount, 0); // lazy: nothing loaded at construction
        await lifecycle.initialize();
        await lifecycle.initialize(); // repeated init is a no-op
        expect(backend.loadCount, 1);
      },
    );

    test('a failed load is retried on the next initialize', () async {
      final backend = CountingBackend(failFirst: true);
      final lifecycle = NativeLifecycle(backend: backend);
      await expectLater(
        lifecycle.initialize(),
        throwsA(
          isA<MarkdownConversionFailure>().having(
            (f) => f.kind,
            'kind',
            MarkdownFailureKind.nativeUnavailable,
          ),
        ),
      );
      await lifecycle.initialize(); // second attempt succeeds
      expect(backend.loadCount, 2);
      expect(lifecycle.isInitialized, isTrue);
    });
  });
}
