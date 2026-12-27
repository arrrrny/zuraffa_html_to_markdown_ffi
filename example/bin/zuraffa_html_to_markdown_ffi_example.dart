// Self-verifying runnable example for zuraffa_html_to_markdown_ffi.
// Exercises REQ-01..REQ-06 from ../EXAMPLE_PLAN.md completely offline.

import 'dart:async';
import 'dart:io';

import 'package:zuraffa_core/zuraffa_core.dart';
import 'package:zuraffa_html_to_markdown_ffi/zuraffa_html_to_markdown_ffi.dart';

final class _AssertionFailure implements Exception {
  _AssertionFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

void _check(bool condition, String message) {
  if (!condition) {
    throw _AssertionFailure(message);
  }
}

void _pass(String reqId, String title) {
  stdout.writeln('[PASS] $reqId: $title');
}

AppFailure? _errOf<T>(Result<T, AppFailure> result) => switch (result) {
  Ok() => null,
  Err(:final failure) => failure,
};

final class _CountingBackend extends NativeBackend {
  _CountingBackend({this.errorToThrow, this.delay = Duration.zero});

  final Object? errorToThrow;
  final Duration delay;
  int loadCalls = 0;

  @override
  Future<void> load() async {
    loadCalls += 1;
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    final error = errorToThrow;
    if (error != null) {
      throw error;
    }
  }
}

Future<void> _runReq01() async {
  _check(
    MarkdownConversionRequest.defaultMaxInputBytes == 10485760,
    'defaultMaxInputBytes != 10485760',
  );

  const emptyReq = MarkdownConversionRequest(html: '');
  _check(emptyReq.byteLength == 0, 'Empty HTML byteLength != 0');
  _check(emptyReq.maxInputBytes == null, 'Default maxInputBytes != null');

  const multiByteHtml = '<p>Café 🚀 Türkçe</p>';
  const req = MarkdownConversionRequest(
    html: multiByteHtml,
    maxInputBytes: 4096,
  );
  _check(req.maxInputBytes == 4096, 'Explicit maxInputBytes not preserved');
  _check(
    req.byteLength > multiByteHtml.length,
    'byteLength (${req.byteLength}) should exceed UTF-16 length (${multiByteHtml.length})',
  );

  const minimalResult = MarkdownConversionResult(markdown: '# Hello');
  _check(minimalResult.id == null, 'Minimal result id != null');
  _check(minimalResult.metadata == null, 'Minimal result metadata != null');
  _check(
    minimalResult.markdown == '# Hello',
    'Minimal result markdown mismatch',
  );

  const fullResult = MarkdownConversionResult(
    id: 'doc-1',
    markdown: '# Title\n\nBody',
    metadata: {'source': 'fixture', 'bytes': 128},
  );
  _check(fullResult.id == 'doc-1', 'Full result id mismatch');
  _check(
    fullResult.metadata?['source'] == 'fixture' &&
        fullResult.metadata?['bytes'] == 128,
    'Full result metadata mismatch',
  );

  _pass('REQ-01', 'Request & Result Models');
}

Future<void> _runReq02() async {
  final MarkdownConversionPort port = MockMarkdownConversionPort(
    scenario: MockMarkdownScenario.nominal,
    maxInputBytes: 1024,
  );
  final context = ZfaContext.root();

  final supported = await port.isSupported(context);
  _check(
    supported.isOk && supported.valueOrNull == true,
    'isSupported != Ok(true)',
  );

  const html =
      '<h1>Product</h1><p>Price: <b>\$9.99</b></p>'
      '<ul><li>Fast</li><li>Cheap</li></ul>';
  final nominal = await port.convert(id: 'nom-1', html: html, context: context);
  _check(nominal.isOk, 'Nominal convert failed: ${_errOf(nominal)}');
  final converted = nominal.valueOrNull!;
  _check(converted.id == 'nom-1', 'Converted id mismatch');
  _check(
    converted.markdown.contains('# Product') &&
        converted.markdown.contains('- Fast') &&
        converted.markdown.contains('- Cheap'),
    'Unexpected markdown output: ${converted.markdown}',
  );

  // Constructor maxInputBytes enforced.
  final tooLarge = await port.convert(
    id: 'big-1',
    html: '<p>${'x' * 2048}</p>',
    context: context,
  );
  _check(tooLarge.isErr, 'Oversize input should return Err');
  _check(
    _errOf(tooLarge) is BoundaryViolationFailure,
    'Oversize input expected BoundaryViolationFailure, got ${_errOf(tooLarge).runtimeType}',
  );

  // Probe: per-call maxInputBytes overrides constructor limit both tighter and looser.
  final tighter = await port.convert(
    id: 'tight-1',
    html: '<p>hello world</p>',
    maxInputBytes: 4,
    context: context,
  );
  _check(tighter.isErr, 'Tighter per-call maxInputBytes did not reject');

  final looser = await port.convert(
    id: 'loose-1',
    html: '<p>${'x' * 2048}</p>',
    maxInputBytes: MarkdownConversionRequest.defaultMaxInputBytes,
    context: context,
  );
  _check(
    looser.isOk,
    'Looser per-call maxInputBytes should override constructor limit',
  );

  // Pre-cancelled context.
  final preCancelledToken = CancellationToken()..cancel('already cancelled');
  final preCancelled = await port.convert(
    id: 'cancel-pre',
    html: '<p>hi</p>',
    context: ZfaContext.root(cancellation: preCancelledToken),
  );
  _check(
    preCancelled.isErr && _errOf(preCancelled) is CancelledFailure,
    'Pre-cancelled context expected CancelledFailure, got ${_errOf(preCancelled)}',
  );

  // Mid-flight cancellation with chunkDelay.
  final slowPort = MockMarkdownConversionPort(
    chunkDelay: const Duration(milliseconds: 25),
  );
  final midToken = CancellationToken();
  final cancelTimer = Timer(
    const Duration(milliseconds: 40),
    () => midToken.cancel('mid-flight'),
  );
  final sw = Stopwatch()..start();
  final midCancelled = await slowPort.convert(
    id: 'cancel-mid',
    html: '<p>${'chunky text ' * 40}</p>',
    context: ZfaContext.root(cancellation: midToken),
  );
  sw.stop();
  cancelTimer.cancel();
  _check(
    midCancelled.isErr && _errOf(midCancelled) is CancelledFailure,
    'Mid-flight cancellation expected CancelledFailure, got ${_errOf(midCancelled)}',
  );
  _check(
    sw.elapsed < const Duration(seconds: 2),
    'Mid-flight cancellation took too long: ${sw.elapsed}',
  );

  _pass('REQ-02', 'Mock Port Nominal, Delay & Size Limits');
}

Future<void> _runReq03() async {
  final expectedValues = {
    MockMarkdownScenario.nominal,
    MockMarkdownScenario.failing,
    MockMarkdownScenario.corruptBoundary,
    MockMarkdownScenario.crashAfter,
  };
  _check(
    MockMarkdownScenario.values.toSet().containsAll(expectedValues) &&
        MockMarkdownScenario.values.length == expectedValues.length,
    'Unexpected MockMarkdownScenario.values: ${MockMarkdownScenario.values}',
  );

  final context = ZfaContext.root();

  final failingPort = MockMarkdownConversionPort(
    scenario: MockMarkdownScenario.failing,
  );
  final failingRes = await failingPort.convert(
    id: 'fail-1',
    html: '<p>x</p>',
    context: context,
  );
  _check(failingRes.isErr, 'failing scenario did not return Err');

  final corruptPort = MockMarkdownConversionPort(
    scenario: MockMarkdownScenario.corruptBoundary,
  );
  final corruptRes = await corruptPort.convert(
    id: 'corrupt-1',
    html: '<p>x</p>',
    context: context,
  );
  _check(corruptRes.isErr, 'corruptBoundary scenario did not return Err');

  final crashAfterTwo = MockMarkdownConversionPort(
    scenario: MockMarkdownScenario.crashAfter,
    callsBeforeCrash: 2,
  );
  _check(
    crashAfterTwo.callsBeforeCrash == 2,
    'callsBeforeCrash getter mismatch',
  );
  final c1 = await crashAfterTwo.convert(
    id: 'c1',
    html: '<p>1</p>',
    context: context,
  );
  final c2 = await crashAfterTwo.convert(
    id: 'c2',
    html: '<p>2</p>',
    context: context,
  );
  final c3 = await crashAfterTwo.convert(
    id: 'c3',
    html: '<p>3</p>',
    context: context,
  );
  _check(c1.isOk && c2.isOk && c3.isErr, 'crashAfter(2) expected Ok, Ok, Err');

  // Probe: crashAfter with callsBeforeCrash: 0 fails immediately on call 1.
  final crashZero = MockMarkdownConversionPort(
    scenario: MockMarkdownScenario.crashAfter,
    callsBeforeCrash: 0,
  );
  final z1 = await crashZero.convert(
    id: 'z1',
    html: '<p>0</p>',
    context: context,
  );
  _check(z1.isErr, 'crashAfter(0) did not fail immediately on call 1');

  _pass('REQ-03', 'Mock Error/Crash/Corrupt Scenarios');
}

Future<void> _runReq04() async {
  // Record typedef round-trip checks.
  const NativeConversionInput input = (
    libraryPath: '/nonexistent/libhtml2md.so',
    html: '<p>hi</p>',
  );
  const NativeConversionOutput output = (
    markdown: 'hi',
    metadata: {'engine': 'fake'},
  );
  _check(
    input.libraryPath == '/nonexistent/libhtml2md.so' &&
        input.html == '<p>hi</p>',
    'NativeConversionInput record mismatch',
  );
  _check(
    output.markdown == 'hi' && output.metadata?['engine'] == 'fake',
    'NativeConversionOutput record mismatch',
  );

  // Lazy + idempotent + concurrent initialize().
  final counting = _CountingBackend(delay: const Duration(milliseconds: 15));
  final lifecycle = NativeLifecycle(counting);
  _check(!lifecycle.isInitialized, 'Lifecycle should start uninitialized');
  final concurrent = await Future.wait([
    lifecycle.initialize(),
    lifecycle.initialize(),
    lifecycle.initialize(),
  ]);
  _check(
    concurrent.every((r) => r.isOk) && lifecycle.isInitialized,
    'Concurrent initialize() should succeed and mark initialized',
  );
  _check(
    counting.loadCalls == 1,
    'Concurrent initialize() called load() ${counting.loadCalls} times (expected 1)',
  );
  final repeat = await lifecycle.initialize();
  _check(
    repeat.isOk && counting.loadCalls == 1,
    'Second initialize() reloaded backend',
  );

  // Failing backend leaves isInitialized false and maps to AppFailure.
  final failingBackend = _CountingBackend(
    errorToThrow: StateError('missing binary'),
  );
  final failingLifecycle = NativeLifecycle(failingBackend);
  final failInit = await failingLifecycle.initialize();
  _check(
    failInit.isErr && !failingLifecycle.isInitialized,
    'Throwing backend should yield Err and stay uninitialized',
  );

  // NativeFfiBackend with nonexistent libraryPath fails cleanly through NativeLifecycle.
  final ffiBackend = NativeFfiBackend(
    libraryPath: '/nonexistent/libhtml2md.so',
  );
  _check(
    ffiBackend.libraryPath == '/nonexistent/libhtml2md.so',
    'NativeFfiBackend.libraryPath mismatch',
  );
  final ffiLifecycle = NativeLifecycle(ffiBackend);
  final ffiInit = await ffiLifecycle.initialize();
  _check(
    ffiInit.isErr && !ffiLifecycle.isInitialized,
    'NativeFfiBackend with nonexistent path should fail cleanly through NativeLifecycle',
  );

  _pass('REQ-04', 'Native Backend Lifecycle & Aliases');
}

Future<void> _runReq05() async {
  final context = ZfaContext.root();

  const unavailable = UnavailableMarkdownConversionPort();
  final unavSupported = await unavailable.isSupported(context);
  _check(
    unavSupported.isOk && unavSupported.valueOrNull == false,
    'UnavailableMarkdownConversionPort.isSupported != Ok(false)',
  );
  final unavConvert = await unavailable.convert(
    id: 'unav-1',
    html: '<p>hi</p>',
    context: context,
  );
  _check(unavConvert.isErr, 'UnavailableMarkdownConversionPort.convert != Err');

  // Cancelled context takes precedence over unavailable error.
  final cancelToken = CancellationToken()..cancel('aborted');
  final unavCancelled = await unavailable.convert(
    id: 'unav-cancel',
    html: '<p>hi</p>',
    context: ZfaContext.root(cancellation: cancelToken),
  );
  _check(
    unavCancelled.isErr && _errOf(unavCancelled) is CancelledFailure,
    'Unavailable port did not prioritize CancelledFailure',
  );

  // NativeMarkdownConversionPort with failing lifecycle + explicit path & limit.
  final nativePort = NativeMarkdownConversionPort(
    computePool: const InlineComputePool(),
    libraryPath: '/nonexistent/libhtml2md.so',
    lifecycle: NativeLifecycle(
      _CountingBackend(errorToThrow: StateError('no native engine')),
    ),
    maxInputBytes: 64,
  );
  _check(
    nativePort.libraryPath == '/nonexistent/libhtml2md.so',
    'NativeMarkdownConversionPort.libraryPath mismatch',
  );
  _check(
    nativePort.maxInputBytes == 64,
    'NativeMarkdownConversionPort.maxInputBytes mismatch',
  );
  final nativeSupported = await nativePort.isSupported(context);
  _check(
    nativeSupported.isOk && nativeSupported.valueOrNull == false,
    'Native port with failing lifecycle should report Ok(false)',
  );
  final nativeOversize = await nativePort.convert(
    id: 'native-big',
    html: '<p>${'a' * 128}</p>',
    context: context,
  );
  _check(
    nativeOversize.isErr && _errOf(nativeOversize) is BoundaryViolationFailure,
    'Native port oversize check failed: ${_errOf(nativeOversize)}',
  );
  final nativeCancelled = await nativePort.convert(
    id: 'native-cancel',
    html: '<p>hi</p>',
    context: ZfaContext.root(cancellation: cancelToken),
  );
  _check(
    nativeCancelled.isErr && _errOf(nativeCancelled) is CancelledFailure,
    'Native port cancel check failed: ${_errOf(nativeCancelled)}',
  );
  final nativeConvert = await nativePort.convert(
    id: 'native-fail',
    html: '<p>hi</p>',
    context: context,
  );
  _check(
    nativeConvert.isErr,
    'Native port with failing lifecycle should return Err on convert',
  );

  // Probe: libraryPath: null handles missing default library gracefully.
  final nullPathPort = NativeMarkdownConversionPort(libraryPath: null);
  final nullSupport = await nullPathPort.isSupported(context);
  _check(
    nullSupport.isOk,
    'NativeMarkdownConversionPort(libraryPath: null).isSupported threw or returned Err unexpectedly',
  );

  _pass('REQ-05', 'Native & Unavailable Ports');
}

Future<void> _runReq06() async {
  final context = ZfaContext.root();
  final mockPort = MockMarkdownConversionPort();
  final module = HtmlToMarkdownModule(port: mockPort);

  _check(
    module.id == 'zuraffa_html_to_markdown',
    'Module id mismatch: ${module.id}',
  );
  _check(module.dependsOn.isEmpty, 'Module dependsOn should be empty');
  _check(identical(module.port, mockPort), 'Module port getter mismatch');
  _check(!module.isStarted && !module.isStopped, 'Module should start idle');

  final startRes = await module.start(context);
  _check(
    startRes.isOk && module.isStarted && !module.isStopped,
    'Module start failed',
  );

  await module.stop();
  _check(!module.isStarted && module.isStopped, 'Module stop failed');

  final restartRes = await module.start(context);
  _check(restartRes.isErr, 'Starting a stopped module should return Err');

  // Probe: module wrapping UnavailableMarkdownConversionPort starts without crashing.
  final unavModule = HtmlToMarkdownModule(
    port: const UnavailableMarkdownConversionPort(),
  );
  final unavStart = await unavModule.start(context);
  _check(
    unavStart.isOk,
    'Module with unavailable port failed to start: ${_errOf(unavStart)}',
  );
  await unavModule.stop();

  final pubspec = File('pubspec.yaml').readAsStringSync();
  _check(
    pubspec.contains('publish_to: none') && pubspec.contains('path: ../'),
    'example/pubspec.yaml must contain publish_to: none and path: ../',
  );

  _pass('REQ-06', 'Module Lifecycle & Pub.dev Example');
}

Future<void> main() async {
  await _runReq01();
  await _runReq02();
  await _runReq03();
  await _runReq04();
  await _runReq05();
  await _runReq06();
  stdout.writeln('ALL CHECKS PASSED');
}
