// Tests for the dart:ffi-backed markdown adapter (issue #6).
//
// The pool-routing, cancellation, size-limit and load-failure cases inject a
// test backend and a recording compute pool, so they run on every host with no
// native binary. The end-to-end cases need the platform native engine and are
// skipped when it is not installed.
import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_core/zuraffa_core.dart';
import 'package:zuraffa_html_to_markdown_ffi/src/native_ffi_library.dart';
import 'package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart';

/// A [NativeBackend] test double: counts loads and can fail them.
class _CountingBackend implements NativeBackend {
  _CountingBackend({this.fail = false});

  final bool fail;
  int loads = 0;

  @override
  Future<void> load() async {
    loads++;
    if (fail) throw StateError('simulated native load failure');
  }
}

/// A [ZfaComputePool] that records the dispatched input and answers a fixed
/// conversion, proving the port routes through the pool without needing the
/// native engine on this host.
class _RecordingPool implements ZfaComputePool {
  bool called = false;
  Object? input;

  @override
  Future<Result<O, AppFailure>> run<I, O>(
    I input,
    O Function(I) work, {
    ZfaContext? context,
  }) async {
    called = true;
    this.input = input;
    return Ok<O, AppFailure>(
      (markdown: '# from pool', metadata: <String, Object?>{'title': 'pool'})
          as O,
    );
  }
}

ZfaContext _root({CancellationToken? cancellation}) =>
    ZfaContext.root(cancellation: cancellation);

/// The platform engine's path when this host has it, else null.
String? _nativeLibraryPath() {
  for (final name in const [
    'ZURAFFA_HTML_TO_MARKDOWN_FFI_LIB_PATH',
    'HTML_TO_MARKDOWN_FFI_LIB_PATH',
  ]) {
    final value = Platform.environment[name];
    if (value != null && value.isNotEmpty && File(value).existsSync()) {
      return value;
    }
  }
  final home = Platform.environment['HOME'];
  if (home == null) return null;
  final libraryName = Platform.isMacOS || Platform.isIOS
      ? 'libhtml_to_markdown_ffi.dylib'
      : Platform.isWindows
      ? 'html_to_markdown_ffi.dll'
      : 'libhtml_to_markdown_ffi.so';
  final path = '$home/.html_to_markdown_ffi/$libraryName';
  return File(path).existsSync() ? path : null;
}

void main() {
  group('compute-pool routing', () {
    test('a conversion runs through the injected ZfaComputePool', () async {
      final pool = _RecordingPool();
      final port = NativeMarkdownConversionPort(
        computePool: pool,
        lifecycle: NativeLifecycle(_CountingBackend()),
      );
      final result = await port.convert(
        id: 'n1',
        html: '<h1>Hi</h1>',
        context: _root(),
      );
      expect(result.isOk, isTrue);
      expect(pool.called, isTrue);
      expect((pool.input! as NativeConversionInput).html, '<h1>Hi</h1>');
      expect(result.valueOrNull!.markdown, '# from pool');
      expect(result.valueOrNull!.metadata, {'title': 'pool'});
      expect(result.valueOrNull!.id, 'n1');
    });

    test('a cancelled context aborts before the pool runs', () async {
      final pool = _RecordingPool();
      final port = NativeMarkdownConversionPort(
        computePool: pool,
        lifecycle: NativeLifecycle(_CountingBackend()),
      );
      final token = CancellationToken()..cancel('user aborted');
      final result = await port.convert(
        id: 'n2',
        html: '<p>x</p>',
        context: _root(cancellation: token),
      );
      expect(result.isErr, isTrue);
      expect(result.errorOrNull, isA<CancelledFailure>());
      expect(pool.called, isFalse);
    });

    test('oversized input is rejected before the pool runs', () async {
      final pool = _RecordingPool();
      final port = NativeMarkdownConversionPort(
        computePool: pool,
        lifecycle: NativeLifecycle(_CountingBackend()),
        maxInputBytes: 16,
      );
      final result = await port.convert(
        id: 'n3',
        html: '<p>this is well over sixteen bytes</p>',
        context: _root(),
      );
      expect(result.isErr, isTrue);
      expect(result.errorOrNull, isA<BoundaryViolationFailure>());
      expect(result.errorOrNull!.code, 'markdown_input_too_large');
      expect(pool.called, isFalse);
    });

    test('a failed native load surfaces the typed failure', () async {
      final port = NativeMarkdownConversionPort(
        computePool: _RecordingPool(),
        lifecycle: NativeLifecycle(_CountingBackend(fail: true)),
      );
      final result = await port.convert(
        id: 'n4',
        html: '<p>x</p>',
        context: _root(),
      );
      expect(result.isErr, isTrue);
      expect(result.errorOrNull!.code, 'markdown_native_unavailable');
      expect(result.errorOrNull!.message, contains('(call "n4")'));
    });

    test('embedded NUL is rejected before the pool runs', () async {
      final pool = _RecordingPool();
      final port = NativeMarkdownConversionPort(
        computePool: pool,
        lifecycle: NativeLifecycle(_CountingBackend()),
      );
      final result = await port.convert(
        id: 'n5',
        html: '<p>a</p>\x00<p>b</p>',
        context: _root(),
      );
      expect(result.isErr, isTrue);
      final failure = result.errorOrNull!;
      expect(failure, isA<BoundaryViolationFailure>());
      expect(failure.code, 'markdown_invalid_input');
      expect(failure.message, contains('embedded NUL'));
      final violation = (failure as BoundaryViolationFailure).violations.single;
      expect(violation.path, '/html');
      expect(pool.called, isFalse);
    });

    test(
      'valid HTML without an embedded NUL still routes through the pool',
      () async {
        final pool = _RecordingPool();
        final port = NativeMarkdownConversionPort(
          computePool: pool,
          lifecycle: NativeLifecycle(_CountingBackend()),
        );
        final result = await port.convert(
          id: 'n6',
          html: '<p>ok</p>',
          context: _root(),
        );
        expect(result.isOk, isTrue);
        expect(pool.called, isTrue);
      },
    );

    test('isSupported reports whether the backend loaded', () async {
      final loaded = NativeMarkdownConversionPort(
        lifecycle: NativeLifecycle(_CountingBackend()),
      );
      expect((await loaded.isSupported(_root())).valueOrNull, isTrue);
      final failed = NativeMarkdownConversionPort(
        lifecycle: NativeLifecycle(_CountingBackend(fail: true)),
      );
      expect((await failed.isSupported(_root())).valueOrNull, isFalse);
    });
  });

  group('negative limits', () {
    test('a negative port limit throws RangeError at construction', () {
      expect(
        () => NativeMarkdownConversionPort(
          computePool: _RecordingPool(),
          lifecycle: NativeLifecycle(_CountingBackend()),
          maxInputBytes: -1,
        ),
        throwsRangeError,
      );
    });

    test(
      'a negative per-request limit is rejected before the pool runs',
      () async {
        final pool = _RecordingPool();
        final port = NativeMarkdownConversionPort(
          computePool: pool,
          lifecycle: NativeLifecycle(_CountingBackend()),
        );
        final result = await port.convert(
          id: 'n-neg',
          html: '',
          maxInputBytes: -1,
          context: _root(),
        );
        expect(result.isErr, isTrue);
        expect(result.errorOrNull, isA<BoundaryViolationFailure>());
        expect(result.errorOrNull!.code, 'markdown_invalid_limit');
        final violation =
            (result.errorOrNull! as BoundaryViolationFailure).violations.single;
        expect(violation.path, '/maxInputBytes');
        expect(pool.called, isFalse);
      },
    );

    test(
      'a zero port limit still accepts empty input (negative control)',
      () async {
        final port = NativeMarkdownConversionPort(
          computePool: _RecordingPool(),
          lifecycle: NativeLifecycle(_CountingBackend()),
          maxInputBytes: 0,
        );
        final result = await port.convert(
          id: 'n-zero',
          html: '',
          context: _root(),
        );
        expect(result.isOk, isTrue);
      },
    );

    test('a zero per-request limit rejects any non-empty input before the pool '
        '(negative control)', () async {
      final pool = _RecordingPool();
      final port = NativeMarkdownConversionPort(
        computePool: pool,
        lifecycle: NativeLifecycle(_CountingBackend()),
      );
      final result = await port.convert(
        id: 'n-zero2',
        html: 'a',
        maxInputBytes: 0,
        context: _root(),
      );
      expect(result.isErr, isTrue);
      expect(result.errorOrNull!.code, 'markdown_input_too_large');
      expect(pool.called, isFalse);
    });
  });

  group('dart:ffi engine', () {
    final libraryPath = _nativeLibraryPath();

    test(
      'converts HTML to Markdown through the real native library',
      () async {
        final port = NativeMarkdownConversionPort(libraryPath: libraryPath);
        final result = await port.convert(
          id: 'real',
          html: '<h1>Hello</h1><p>World</p>',
          context: _root(),
        );
        expect(result.isOk, isTrue, reason: '${result.errorOrNull}');
        expect(result.valueOrNull!.markdown, contains('# Hello'));
        expect(result.valueOrNull!.markdown, contains('World'));
      },
      skip: libraryPath == null
          ? 'the native markdown engine is not installed on this host'
          : false,
    );

    test(
      'embedded NUL is rejected instead of truncated',
      () async {
        final library = NativeFfiLibrary.open(path: libraryPath);
        expect(
          () => library.convert('<p>a</p>\x00<p>b</p>'),
          throwsA(
            isA<ArgumentError>().having(
              (error) => error.message,
              'message',
              contains('embedded NUL'),
            ),
          ),
        );
      },
      skip: libraryPath == null
          ? 'the native markdown engine is not installed on this host'
          : false,
    );

    test('a missing library path fails the load cleanly', () async {
      final lifecycle = NativeLifecycle(
        NativeFfiBackend(libraryPath: '/nonexistent/zuraffa-markdown.so'),
      );
      final result = await lifecycle.initialize();
      expect(result.isErr, isTrue);
      expect(result.errorOrNull!.code, 'markdown_native_unavailable');
      expect(lifecycle.isInitialized, isFalse);
    });

    test("an empty libraryPath resolves the platform default instead of failing on '.'", () async {
      final lifecycle = NativeLifecycle(NativeFfiBackend(libraryPath: ''));
      final result = await lifecycle.initialize();
      if (libraryPath != null) {
        // The engine is installed: '' must load it exactly like null does.
        expect(result.isOk, isTrue, reason: '${result.errorOrNull}');
      } else {
        // No engine installed: the failure must be the real resolution
        // failure, not the empty-path bug that reports '.'.
        expect(result.isErr, isTrue);
        expect(
          result.errorOrNull!.message,
          isNot(contains('No native markdown engine at .')),
        );
      }
    });
  });
}
