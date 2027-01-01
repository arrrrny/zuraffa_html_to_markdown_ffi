// Contract tests for the v8 markdown conversion port (issue #1, ZHM-V8-000;
// v8 migration issue #4).
//
// These tests pin the behavior the port must provide. They run WITHOUT any
// native download — the pure-Dart mock and the lifecycle/failure contracts are
// exercised entirely in process. Platform-adapter (native) tests are explicit
// and reported separately (see test/native/ and doc/migration.md).
//
// Behaviors pinned here:
//   - conversion cancellation through ZfaContext (a cancelled context aborts
//     with a typed CancelledFailure)
//   - malformed HTML (surfaced as a structured, non-retryable failure)
//   - oversized input (rejected before conversion with a boundary violation)
//   - unavailable native binary (typed native-unavailable failure, not a crash)
//   - repeated initialization (idempotent; the binary loads once)
//   - a pure-Dart mock that needs no native library at all
//   - the HtmlToMarkdownModule ZfaModule lifecycle
import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:zuraffa_core/zuraffa_core.dart';
import 'package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart';

/// A [NativeBackend] test double that counts loads and can fail the first one.
class CountingBackend implements NativeBackend {
  CountingBackend({this.failFirst = false});

  final bool failFirst;
  int loadCount = 0;

  @override
  Future<void> load() async {
    loadCount++;
    if (failFirst && loadCount == 1) {
      throw StateError('simulated load failure');
    }
  }
}

/// A [NativeBackend] whose load is asynchronous: the flag flips only after the
/// awaited work finishes, so a lifecycle that does not await it observes
/// `loaded == false`.
class AsyncCountingBackend implements NativeBackend {
  bool loaded = false;
  int loads = 0;

  @override
  Future<void> load() async {
    loads++;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    loaded = true;
  }
}

ZfaContext rootContext({CancellationToken? cancellation}) =>
    ZfaContext.root(cancellation: cancellation);

void main() {
  group('pure-Dart mock — no native download', () {
    test('converts HTML to Markdown deterministically', () async {
      final port = MockMarkdownConversionPort();
      final result = await port.convert(
        id: 't1',
        html: '<h1>Hello</h1><p>World</p>',
        context: rootContext(),
      );
      final value = result.valueOrNull!;
      expect(value.markdown, contains('# Hello'));
      expect(value.markdown, contains('World'));
    });

    test('inline code keeps its closing backtick', () async {
      final port = MockMarkdownConversionPort();
      final result = await port.convert(
        id: 't1-code',
        html: '<p>Call <code>foo()</code> now</p>',
        context: rootContext(),
      );
      expect(result.valueOrNull!.markdown, contains('`foo()`'));
    });

    test(
      'an attribute-bearing code tag keeps its backticks balanced',
      () async {
        final port = MockMarkdownConversionPort();
        final result = await port.convert(
          id: 't1-code-class',
          html: '<p>Use <code class="language-dart">foo</code> here</p>',
          context: rootContext(),
        );
        expect(result.valueOrNull!.markdown, contains('`foo`'));
      },
    );

    test('a stray closing code tag writes no backtick', () async {
      final port = MockMarkdownConversionPort();
      final result = await port.convert(
        id: 't1-code-stray',
        html: '<p>a</code>b</p>',
        context: rootContext(),
      );
      expect(result.valueOrNull!.markdown, isNot(contains('`')));
    });

    test('a repeated closing code tag writes one closing backtick', () async {
      final port = MockMarkdownConversionPort();
      final result = await port.convert(
        id: 't1-code-repeat',
        html: '<p><code>a</code></code></p>',
        context: rootContext(),
      );
      expect(result.valueOrNull!.markdown, '`a`');
    });

    test(
      'isSupported is true for the mock without any native library',
      () async {
        final port = MockMarkdownConversionPort();
        final supported = await port.isSupported(rootContext());
        expect(supported.valueOrNull, isTrue);
      },
    );

    test('a scripted failure scenario surfaces a structured failure', () async {
      final port = MockMarkdownConversionPort(
        scenario: MockMarkdownScenario.failing,
      );
      final result = await port.convert(
        id: 't2',
        html: '<p>x</p>',
        context: rootContext(),
      );
      expect(result.isErr, isTrue);
      expect(result.errorOrNull, isA<UnexpectedFailure>());
      expect(result.errorOrNull!.code, 'markdown_conversion');
    });

    test('the corrupt-boundary scenario fails every conversion', () async {
      final port = MockMarkdownConversionPort(
        scenario: MockMarkdownScenario.corruptBoundary,
      );
      final result = await port.convert(
        id: 't2b',
        html: '<p>x</p>',
        context: rootContext(),
      );
      expect(result.isErr, isTrue);
      expect(result.errorOrNull, isA<UnexpectedFailure>());
      expect(result.errorOrNull!.code, 'markdown_conversion');
      expect(
        result.errorOrNull!.message,
        'Mock corrupt-boundary scenario: malformed input.',
      );
    });

    test(
      'the crash-after scenario succeeds for callsBeforeCrash then fails',
      () async {
        final port = MockMarkdownConversionPort(
          scenario: MockMarkdownScenario.crashAfter,
          callsBeforeCrash: 2,
        );
        for (var call = 0; call < 2; call++) {
          final ok = await port.convert(
            id: 't2c-$call',
            html: '<p>ok</p>',
            context: rootContext(),
          );
          expect(ok.isOk, isTrue);
        }
        final crashed = await port.convert(
          id: 't2c-crash',
          html: '<p>ok</p>',
          context: rootContext(),
        );
        expect(crashed.isErr, isTrue);
        expect(crashed.errorOrNull, isA<UnexpectedFailure>());
        expect(crashed.errorOrNull!.code, 'markdown_conversion');
        expect(
          crashed.errorOrNull!.message,
          'Mock crash-after scenario: backend crashed.',
        );
      },
    );

    test(
      'the crash-after scenario defaults to crashing on the first call',
      () async {
        final port = MockMarkdownConversionPort(
          scenario: MockMarkdownScenario.crashAfter,
        );
        final result = await port.convert(
          id: 't2d',
          html: '<p>x</p>',
          context: rootContext(),
        );
        expect(result.isErr, isTrue);
        expect(result.errorOrNull, isA<UnexpectedFailure>());
      },
    );
  });

  group('mock rendering edges', () {
    Future<String> convert(String html) async {
      final port = MockMarkdownConversionPort();
      final result = await port.convert(
        id: 't-edge',
        html: html,
        context: rootContext(),
      );
      return result.valueOrNull!.markdown;
    }

    test('head content is skipped and the body after it converts', () async {
      expect(
        await convert(
          '<title>T</title><script>j()</script><style>s{}</style>'
          '<p>after</p>',
        ),
        'after',
      );
    });

    test('each head-ish closing tag restores the body', () async {
      // One tag per case: a later closing tag would mask a broken earlier one.
      expect(await convert('<head></head><p>a</p>'), 'a');
      expect(await convert('<title>T</title><p>a</p>'), 'a');
      expect(await convert('<script>j()</script><p>a</p>'), 'a');
      expect(await convert('<style>s{}</style><p>a</p>'), 'a');
    });

    test('trailing text inside an unclosed head is skipped', () async {
      expect(await convert('<head>hidden'), isEmpty);
    });

    test('br renders a hard line break', () async {
      expect(await convert('a<br>b'), 'a  \nb');
    });

    test('lists render as bullet lines', () async {
      expect(
        await convert('<ul><li>one</li><li>two</li></ul>'),
        '- one\n- two',
      );
    });

    test('p and div boundaries flush the paragraph', () async {
      expect(
        await convert('<p>a</p>tail1<div>b</div>tail2'),
        'a\ntail1\nb\ntail2',
      );
    });

    test('single-quoted attributes are extracted', () async {
      expect(
        await convert("<img src='pic.png' alt='a picture'>"),
        '![a picture](pic.png)',
      );
    });

    test(
      'a heading-looking tag does not leak a level into a heading close',
      () async {
        // `_isHeadingTag` requires length 2: `h9x` is not a heading, so the
        // closing `</h2>` renders at the default level 1, not level 9.
        expect(await convert('<h9x>text</h2>'), '# text');
      },
    );

    test('a closing tag that merely starts with /h is not a heading', () async {
      // `startsWith('/h')` alone must not open the heading branch: `</hello>`
      // is not a heading close and must not wrap the buffered text.
      expect(await convert('<hello>text</hello>'), 'text');
    });

    test(
      'an unknown h-prefixed tag is not a heading and does not throw',
      () async {
        expect(await convert('<p>a</p><hr><p>b</p>'), 'a\nb');
      },
    );
  });

  group('issue #28 parser regressions', () {
    Future<String> convert(String html) async {
      final port = MockMarkdownConversionPort();
      final result = await port.convert(
        id: 't28',
        html: html,
        context: rootContext(),
      );
      return result.valueOrNull!.markdown;
    }

    test('script with a type attribute leaks nothing', () async {
      expect(
        await convert(
          '<script type="text/javascript">secret()</script><p>ok</p>',
        ),
        'ok',
      );
    });

    test('style with a type attribute leaks nothing', () async {
      expect(
        await convert('<style type="text/css">body{}</style><p>ok</p>'),
        'ok',
      );
    });

    test('head/title leak is contained even when title closes early', () async {
      expect(
        await convert(
          '<head><title>T</title><meta name="x">LEAKED</head><p>ok</p>',
        ),
        'ok',
      );
    });

    test('uppercase head/title tags are skipped too', () async {
      expect(await convert('<HEAD><TITLE>T</TITLE></HEAD><p>ok</p>'), 'ok');
    });

    test('an attributed h2 renders at level 2', () async {
      expect(
        await convert('<h2 class="title">Subheading</h2>'),
        '## Subheading',
      );
    });

    test('h0 and h9 are ignored as non-headings', () async {
      expect(await convert('<h0>zero</h0>'), 'zero');
      expect(await convert('<h9>nine</h9>'), 'nine');
    });

    test(
      'an unclosed heading is flushed with its level before a paragraph',
      () async {
        expect(
          await convert('<h2>Unclosed heading<p>para</p>'),
          '## Unclosed heading\npara',
        );
      },
    );

    test(
      'a p with attributes flushes at the next p, not concatenated',
      () async {
        expect(await convert('<p class="a">one<p class="b">two'), 'one\ntwo');
      },
    );

    test('data-* attributes are not mistaken for real ones', () async {
      expect(
        await convert('<a data-href="https://evil.example">text</a>'),
        'text',
      );
      final img = await convert('<img data-src="evil.png" data-alt="evil">');
      expect(img, isNot(contains('evil')));
    });

    test('<imgfoo> is not an image and its text survives', () async {
      expect(await convert('<imgfoo>hello</imgfoo>'), 'hello');
    });

    test('a tab before href opens a link', () async {
      expect(
        await convert('<a\thref="https://example.com">tab</a>'),
        '[tab](https://example.com)',
      );
    });

    test(
      'a > inside a quoted attribute and inside a comment is safe',
      () async {
        expect(
          await convert('<a title="1 > 0" href="https://example.com">gt</a>'),
          '[gt](https://example.com)',
        );
        expect(await convert('<!-- a > b --><p>ok</p>'), 'ok');
      },
    );

    test('an unclosed list emits a bullet per item', () async {
      expect(
        await convert('<ul><li>first<li>second</ul>'),
        '- first\n- second',
      );
    });

    test('nested links keep both delimiters balanced', () async {
      expect(
        await convert(
          '<a href="https://outer.example">outer '
          '<a href="https://inner.example">inner</a> tail</a>',
        ),
        '[outer [inner](https://inner.example) tail](https://outer.example)',
      );
    });

    test('nested code keeps backticks balanced; <br/> is a break', () async {
      expect(await convert('<code>a <code>b</code> c</code>'), '`a `b` c`');
      expect(await convert('a<br/>b'), 'a  \nb');
    });
  });

  group('cancellation', () {
    test('a cancelled context aborts with the cancelled failure', () async {
      final port = MockMarkdownConversionPort();
      final token = CancellationToken()..cancel('user aborted');
      final result = await port.convert(
        id: 't3',
        html: '<p>slow</p>',
        context: rootContext(cancellation: token),
      );
      expect(result.isErr, isTrue);
      expect(result.errorOrNull, isA<CancelledFailure>());
    });

    test('cancellation is honored mid-conversion', () async {
      final port = MockMarkdownConversionPort(
        // A slow mock that checks the context between chunks. The margins are
        // wide on purpose: a 5ms/12ms pair races the event loop, while 200ms
        // per chunk against a 20ms cancel is deterministic.
        chunkDelay: const Duration(milliseconds: 200),
      );
      final token = CancellationToken();
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 20), () {
          token.cancel('mid-flight');
        }),
      );
      final result = await port.convert(
        id: 't4',
        html: '<p>${'x' * 200}</p>',
        context: rootContext(cancellation: token),
      );
      expect(result.isErr, isTrue);
      expect(result.errorOrNull, isA<CancelledFailure>());
    });
    test('a long text node stays cancellable between chunks', () async {
      // No tags: the per-tag delay in `_render` never runs, so only the
      // per-chunk delay in `_writeChunked` keeps the 125-chunk write alive
      // long enough for the 150ms cancel.
      final port = MockMarkdownConversionPort(
        chunkDelay: const Duration(milliseconds: 20),
      );
      final token = CancellationToken();
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 150), () {
          token.cancel('mid-text');
        }),
      );
      final result = await port.convert(
        id: 't4b',
        html: 'x' * 2000,
        context: rootContext(cancellation: token),
      );
      expect(result.isErr, isTrue);
      expect(result.errorOrNull, isA<CancelledFailure>());
    });
  });

  group('size limits', () {
    test('oversized input is rejected before conversion', () async {
      final port = MockMarkdownConversionPort(maxInputBytes: 16);
      const html = '<p>this is well over sixteen bytes</p>';
      final result = await port.convert(
        id: 't5',
        html: html,
        context: rootContext(),
      );
      expect(result.isErr, isTrue);
      expect(result.errorOrNull, isA<BoundaryViolationFailure>());
      expect(result.errorOrNull!.code, 'markdown_input_too_large');
      final bytes = MarkdownConversionRequest(html: html).byteLength;
      expect(
        result.errorOrNull!.message,
        'Input of $bytes bytes exceeds the limit of 16 (call "t5").',
      );
      final violation =
          (result.errorOrNull! as BoundaryViolationFailure).violations.single;
      expect(violation.path, '/html');
      expect(violation.expected, '<= 16 bytes');
      expect(violation.actual, '$bytes bytes');
    });

    test('byteLength matches utf8.encode byte counts across ASCII, 2/3/4-byte and surrogate cases', () {
      // Parity contract (issue #33): byteLength must equal utf8.encode(html).length
      // for every case, computed with zero allocation instead of a full copy.
      const cases = <(String, int)>[
        ('', 0), // empty
        ('abc', 3), // 1-byte ASCII
        ('Café', 5), // 2-byte é (U+00E9)
        ('€Ş', 5), // 3-byte € (U+20AC) + 2-byte Ş (U+015E)
        ('🚀', 4), // valid surrogate pair (U+1F680)
        ('\uD800', 3), // lone high surrogate -> U+FFFD replacement
        ('\uDC00', 3), // lone low surrogate -> U+FFFD replacement
        ('\uD800a', 4), // lone high surrogate followed by ASCII
        ('\uD83D\uDE80', 4), // valid surrogate pair (U+1F680) via escapes
      ];
      for (final (html, expected) in cases) {
        expect(
          MarkdownConversionRequest(html: html).byteLength,
          utf8.encode(html).length,
          reason:
              'byteLength must equal utf8.encode length for ${html.codeUnits}',
        );
        expect(
          MarkdownConversionRequest(html: html).byteLength,
          expected,
          reason: 'expected $expected bytes for ${html.codeUnits}',
        );
      }
    });

    test('input within the limit converts normally', () async {
      final port = MockMarkdownConversionPort(maxInputBytes: 1024);
      final result = await port.convert(
        id: 't6',
        html: '<p>ok</p>',
        context: rootContext(),
      );
      expect(result.valueOrNull!.markdown, contains('ok'));
    });

    test('an explicit per-request limit equal to the default loosens a tight port', () async {
      // Regression: a request limit equal to defaultMaxInputBytes used to be
      // treated as "unspecified", so the constructor's tight limit won and the
      // caller could not loosen it. A non-null request limit is honored
      // verbatim.
      final port = MockMarkdownConversionPort(maxInputBytes: 16);
      final result = await port.convert(
        id: 't6b',
        html: '<p>well over sixteen bytes but under the default</p>',
        maxInputBytes: MarkdownConversionRequest.defaultMaxInputBytes,
        context: rootContext(),
      );
      expect(result.valueOrNull!.markdown, contains('well over sixteen bytes'));
    });
  });

  group('unavailable native binary', () {
    test('a port with no backend surfaces a typed failure', () async {
      const port = UnavailableMarkdownConversionPort();
      final supported = await port.isSupported(rootContext());
      expect(supported.valueOrNull, isFalse);
      final result = await port.convert(
        id: 't7',
        html: '<p>x</p>',
        context: rootContext(),
      );
      expect(result.isErr, isTrue);
      expect(result.errorOrNull, isA<UnexpectedFailure>());
      expect(result.errorOrNull!.code, 'markdown_native_unavailable');
      expect(
        result.errorOrNull!.message,
        'No native markdown backend is available on this host. (call "t7")',
      );
    });

    test('a cancelled context wins over the unavailable failure', () async {
      const port = UnavailableMarkdownConversionPort();
      final token = CancellationToken()..cancel('user aborted');
      final result = await port.convert(
        id: 't7b',
        html: '<p>x</p>',
        context: rootContext(cancellation: token),
      );
      expect(result.isErr, isTrue);
      expect(result.errorOrNull, isA<CancelledFailure>());
    });
  });

  group('lazy native-binary lifecycle', () {
    test(
      'initialization is lazy and idempotent — the backend loads once',
      () async {
        final backend = CountingBackend();
        final lifecycle = NativeLifecycle(backend);
        expect(backend.loadCount, 0); // lazy: nothing loaded at construction
        expect((await lifecycle.initialize()).isOk, isTrue);
        expect((await lifecycle.initialize()).isOk, isTrue); // a no-op
        expect(backend.loadCount, 1);
      },
    );

    test('a failed load is retried on the next initialize', () async {
      final backend = CountingBackend(failFirst: true);
      final lifecycle = NativeLifecycle(backend);
      final first = await lifecycle.initialize();
      expect(first.isErr, isTrue);
      expect(first.errorOrNull, isA<UnexpectedFailure>());
      expect(first.errorOrNull!.code, 'markdown_native_unavailable');
      expect(
        first.errorOrNull!.message,
        startsWith('Native markdown backend failed to load:'),
      );
      // No call id was supplied, so the message carries no `(call "…")` suffix.
      expect(first.errorOrNull!.message, isNot(contains('(call')));
      final second = await lifecycle.initialize(); // second attempt succeeds
      expect(second.isOk, isTrue);
      expect(backend.loadCount, 2);
      expect(lifecycle.isInitialized, isTrue);
    });

    test('concurrent initialize calls share one load', () async {
      final backend = AsyncCountingBackend();
      final lifecycle = NativeLifecycle(backend);
      final first = lifecycle.initialize();
      final second = lifecycle.initialize();
      expect(identical(first, second), isFalse); // wrappers differ
      final results = await Future.wait([first, second]);
      expect(results.every((r) => r.isOk), isTrue);
      expect(backend.loads, 1);
      expect(lifecycle.isInitialized, isTrue);
    });

    test('initialize awaits an asynchronous load', () async {
      final backend = AsyncCountingBackend();
      final lifecycle = NativeLifecycle(backend);
      final result = await lifecycle.initialize();
      expect(result.isOk, isTrue);
      expect(
        backend.loaded,
        isTrue,
        reason: 'initialize must await load(), not fire and forget it',
      );
      expect(lifecycle.isInitialized, isTrue);
    });
  });

  group('HtmlToMarkdownModule', () {
    test('exposes its identity and starts/stops idempotently', () async {
      final module = HtmlToMarkdownModule(port: MockMarkdownConversionPort());
      expect(module.id, 'zuraffa_html_to_markdown');
      expect(module.dependsOn, isEmpty);
      final started = await module.start(rootContext());
      expect(started.isOk, isTrue);
      await module.stop();
      await module.stop(); // idempotent
    });

    test('the port getter returns the exact injected instance', () {
      final port = MockMarkdownConversionPort();
      final module = HtmlToMarkdownModule(port: port);
      expect(identical(module.port, port), isTrue);
    });

    test('starts in the idle state before any start/stop', () {
      final module = HtmlToMarkdownModule(port: MockMarkdownConversionPort());
      expect(module.isStarted, isFalse);
      expect(module.isStopped, isFalse);
    });

    test('a cancelled context is refused with CancelledFailure and stays not started', () async {
      final module = HtmlToMarkdownModule(port: MockMarkdownConversionPort());
      final token = CancellationToken()..cancel('user aborted');
      final result = await module.start(rootContext(cancellation: token));
      expect(result.isErr, isTrue);
      expect(result.errorOrNull, isA<CancelledFailure>());
      expect(module.isStarted, isFalse);
      expect(module.isStopped, isFalse);
    });

    test('an expired deadline is refused with TimeoutFailure and stays not started', () async {
      final module = HtmlToMarkdownModule(port: MockMarkdownConversionPort());
      final context = ZfaContext.root(
        deadline: DateTime.now().subtract(const Duration(seconds: 1)),
      );
      final result = await module.start(context);
      expect(result.isErr, isTrue);
      expect(result.errorOrNull, isA<TimeoutFailure>());
      expect(module.isStarted, isFalse);
      expect(module.isStopped, isFalse);
    });

    test('a nominal start/stop cycle flips the lifecycle flags and stop is idempotent', () async {
      final module = HtmlToMarkdownModule(port: MockMarkdownConversionPort());
      expect((await module.start(rootContext())).isOk, isTrue);
      expect(module.isStarted, isTrue);
      expect(module.isStopped, isFalse);
      await module.stop();
      expect(module.isStarted, isFalse);
      expect(module.isStopped, isTrue);
      await module.stop(); // idempotent
      expect(module.isStarted, isFalse);
      expect(module.isStopped, isTrue);
    });

    test('start after stop returns PolicyDeniedFailure and keeps the module stopped', () async {
      final module = HtmlToMarkdownModule(port: MockMarkdownConversionPort());
      await module.start(rootContext());
      await module.stop();
      final restart = await module.start(rootContext());
      expect(restart.isErr, isTrue);
      expect(restart.errorOrNull, isA<PolicyDeniedFailure>());
      expect(restart.errorOrNull!.code, 'markdown_module_stopped');
      expect(module.isStarted, isFalse);
      expect(module.isStopped, isTrue);
    });

    test('an aborted context on a stopped module reports the abort, not the denial', () async {
      final module = HtmlToMarkdownModule(port: MockMarkdownConversionPort());
      await module.start(rootContext());
      await module.stop();
      final token = CancellationToken()..cancel('user aborted');
      final result = await module.start(rootContext(cancellation: token));
      expect(result.isErr, isTrue);
      expect(result.errorOrNull, isA<CancelledFailure>());
      expect(module.isStarted, isFalse);
      expect(module.isStopped, isTrue);
    });
  });

  group('crash-after budget accounting', () {
    test('callsBeforeCrash: -1 throws RangeError', () {
      expect(
        () => MockMarkdownConversionPort(
          scenario: MockMarkdownScenario.crashAfter,
          callsBeforeCrash: -1,
        ),
        throwsRangeError,
      );
    });

    test(
      'an oversized call under crashAfter does not consume the budget',
      () async {
        final port = MockMarkdownConversionPort(
          scenario: MockMarkdownScenario.crashAfter,
          callsBeforeCrash: 1,
          maxInputBytes: 2,
        );
        final oversized = await port.convert(
          id: 't-oversized',
          html: '<p>oversized</p>',
          context: rootContext(),
        );
        expect(oversized.isErr, isTrue);
        expect(oversized.errorOrNull, isA<BoundaryViolationFailure>());
        expect(oversized.errorOrNull!.code, 'markdown_input_too_large');

        final ok = await port.convert(
          id: 't-ok',
          html: 'a',
          context: rootContext(),
        );
        expect(ok.isOk, isTrue);

        final crashed = await port.convert(
          id: 't-crash',
          html: 'a',
          context: rootContext(),
        );
        expect(crashed.isErr, isTrue);
        expect(crashed.errorOrNull, isA<UnexpectedFailure>());
        expect(crashed.errorOrNull!.code, 'markdown_conversion');
      },
    );

    test('a mid-flight-cancelled call under crashAfter does not consume the budget', () async {
      final port = MockMarkdownConversionPort(
        scenario: MockMarkdownScenario.crashAfter,
        callsBeforeCrash: 1,
        chunkDelay: const Duration(milliseconds: 200),
      );
      final token = CancellationToken();
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 20), () {
          token.cancel('mid-flight');
        }),
      );
      final cancelled = await port.convert(
        id: 't-cancel',
        html: '<p>${'x' * 200}</p>',
        context: rootContext(cancellation: token),
      );
      expect(cancelled.isErr, isTrue);
      expect(cancelled.errorOrNull, isA<CancelledFailure>());

      final ok = await port.convert(
        id: 't-ok2',
        html: '<p>ok</p>',
        context: rootContext(),
      );
      expect(ok.isOk, isTrue);

      final crashed = await port.convert(
        id: 't-crash2',
        html: '<p>ok</p>',
        context: rootContext(),
      );
      expect(crashed.isErr, isTrue);
      expect(crashed.errorOrNull, isA<UnexpectedFailure>());
      expect(crashed.errorOrNull!.code, 'markdown_conversion');
    });

    test(
      'the negative control: crashAfter(0) still fails on the first call',
      () async {
        final port = MockMarkdownConversionPort(
          scenario: MockMarkdownScenario.crashAfter,
          callsBeforeCrash: 0,
        );
        final first = await port.convert(
          id: 't-neg',
          html: '<p>ok</p>',
          context: rootContext(),
        );
        expect(first.isErr, isTrue);
        expect(first.errorOrNull, isA<UnexpectedFailure>());
        expect(first.errorOrNull!.code, 'markdown_conversion');
      },
    );
  });

  group('negative limits', () {
    test('a negative port limit throws RangeError at construction', () {
      expect(
        () => MockMarkdownConversionPort(maxInputBytes: -1),
        throwsRangeError,
      );
    });

    test('a negative per-request limit is an invalid boundary, not oversized input', () async {
      final port = MockMarkdownConversionPort();
      final result = await port.convert(
        id: 't-neg',
        html: '',
        maxInputBytes: -1,
        context: rootContext(),
      );
      expect(result.isErr, isTrue);
      expect(result.errorOrNull, isA<BoundaryViolationFailure>());
      expect(result.errorOrNull!.code, 'markdown_invalid_limit');
      final violation =
          (result.errorOrNull! as BoundaryViolationFailure).violations.single;
      expect(violation.path, '/maxInputBytes');
      expect(violation.expected, '>= 0');
      expect(violation.actual, '-1');
      expect(
        result.errorOrNull!.message,
        'maxInputBytes must be non-negative, got -1 (call "t-neg").',
      );
    });

    test(
      'a zero port limit still accepts empty input (negative control)',
      () async {
        final port = MockMarkdownConversionPort(maxInputBytes: 0);
        final result = await port.convert(
          id: 't-zero',
          html: '',
          context: rootContext(),
        );
        expect(result.isOk, isTrue);
      },
    );

    test(
      'a zero per-request limit rejects any non-empty input (negative control)',
      () async {
        final port = MockMarkdownConversionPort();
        final result = await port.convert(
          id: 't-zero2',
          html: 'a',
          maxInputBytes: 0,
          context: rootContext(),
        );
        expect(result.isErr, isTrue);
        expect(result.errorOrNull!.code, 'markdown_input_too_large');
      },
    );
  });
}
