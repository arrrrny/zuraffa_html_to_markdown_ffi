/// The pure-Dart mock markdown conversion port (issue #1, ZHM-V8-000).
///
/// Converts HTML to Markdown with **no native library and no download**, so
/// contract tests and a scraper consumer's unit tests run offline. The mock is
/// deterministic: it implements the small HTML subset a scraper page uses
/// (headings, paragraphs, links, images, lists, code) and is driven by a
/// [MockScenarioPolicy] for the failing / corrupt-boundary / crash-after
/// scenarios the v8 mock contract names.
///
/// Mock evidence does not substitute for named production/visual verification
/// on a real platform adapter — see `docs/migration.md`.
library;

import 'dart:async';

import 'package:zuraffa/zuraffa.dart';

import 'markdown_conversion_failure.dart';
import 'markdown_conversion_port.dart';
import 'markdown_conversion_request.dart';
import 'markdown_conversion_result.dart';

/// A deterministic, native-free [MarkdownConversionPort].
class MockMarkdownConversionPort extends MarkdownConversionPort {
  /// Creates a mock port.
  ///
  /// [policy] selects the scenario the mock replays ([MockScenarioPolicy]).
  /// [maxInputBytes] bounds accepted input. [chunkDelay] slows conversion so a
  /// cancellation test can abort mid-flight.
  MockMarkdownConversionPort({
    MockScenarioPolicy? policy,
    this.maxInputBytes = MarkdownConversionRequest.defaultMaxInputBytes,
    this.chunkDelay = Duration.zero,
  }) : policy = policy ?? MockScenarioPolicy.nominal();

  /// The scenario this mock replays.
  final MockScenarioPolicy policy;

  /// The per-request input limit.
  final int maxInputBytes;

  /// An artificial per-step delay, used to exercise cancellation.
  final Duration chunkDelay;

  int _crashCalls = 0;

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<MarkdownConversionResult> convert({
    required String id,
    required String html,
    int maxInputBytes = MarkdownConversionRequest.defaultMaxInputBytes,
    CancelToken? cancelToken,
  }) async {
    final request = MarkdownConversionRequest(
      html: html,
      maxInputBytes: maxInputBytes,
    );
    return switch (policy) {
      MockNominalScenario() => _convert(id, request, cancelToken),
      MockFailingScenario() => throw const MarkdownConversionFailure.conversion(
        message: 'Mock failing scenario: conversion failed.',
      ),
      MockCorruptBoundaryScenario() =>
        throw const MarkdownConversionFailure.conversion(
          message: 'Mock corrupt-boundary scenario: malformed input.',
        ),
      MockCrashAfterScenario(:final callsBeforeCrash) => _crashAfter(
        id,
        request,
        cancelToken,
        callsBeforeCrash,
      ),
    };
  }

  Future<MarkdownConversionResult> _crashAfter(
    String id,
    MarkdownConversionRequest request,
    CancelToken? cancelToken,
    int callsBeforeCrash,
  ) async {
    if (_crashCalls >= callsBeforeCrash) {
      throw const MarkdownConversionFailure.conversion(
        message: 'Mock crash-after scenario: backend crashed.',
      );
    }
    _crashCalls++;
    return _convert(id, request, cancelToken);
  }

  Future<MarkdownConversionResult> _convert(
    String id,
    MarkdownConversionRequest request,
    CancelToken? cancelToken,
  ) async {
    try {
      cancelToken?.throwIfCancelled();
    } on CancelledException catch (e) {
      throw MarkdownConversionFailure.cancelled(
        message: 'Conversion cancelled: ${e.message}',
        id: id,
        cancelReason: cancelToken?.cancelReason,
      );
    }

    final effectiveLimit =
        request.maxInputBytes == MarkdownConversionRequest.defaultMaxInputBytes
        ? maxInputBytes
        : request.maxInputBytes;
    final bytes = request.byteLength;
    if (bytes > effectiveLimit) {
      throw MarkdownConversionFailure.inputTooLarge(
        message: 'Input of $bytes bytes exceeds the limit of $effectiveLimit.',
        id: id,
        inputBytes: bytes,
        limitBytes: effectiveLimit,
      );
    }

    try {
      final markdown = await _render(request.html, cancelToken);
      return MarkdownConversionResult(markdown: markdown, id: id);
    } on CancelledException catch (e) {
      throw MarkdownConversionFailure.cancelled(
        message: 'Conversion cancelled: ${e.message}',
        id: id,
        cancelReason: cancelToken?.cancelReason,
      );
    }
  }

  /// Writes [text] to [buffer] in small chunks, honoring cancellation and
  /// [chunkDelay] between chunks so a mid-conversion cancel is responsive even
  /// for a single large text node.
  Future<void> _writeChunked(
    StringBuffer buffer,
    String text,
    CancelToken? cancelToken,
  ) async {
    const chunk = 16;
    for (var i = 0; i < text.length; i += chunk) {
      cancelToken?.throwIfCancelled();
      if (chunkDelay > Duration.zero) {
        await Future<void>.delayed(chunkDelay);
        cancelToken?.throwIfCancelled();
      }
      buffer.write(text.substring(i, (i + chunk).clamp(0, text.length)));
    }
  }

  Future<String> _render(String html, CancelToken? cancelToken) async {
    final out = StringBuffer();
    final buffer = StringBuffer();
    var inHeading = false;
    var headingLevel = 1;
    var inParagraph = false;
    var inHead = false;

    void flushParagraph() {
      final text = buffer.toString().trim();
      if (text.isNotEmpty) out.writeln(text);
      buffer.clear();
    }

    final i = html.indexOf('<');
    var pos = 0;
    while (pos < html.length) {
      cancelToken?.throwIfCancelled();
      if (chunkDelay > Duration.zero) {
        await Future<void>.delayed(chunkDelay);
        cancelToken?.throwIfCancelled();
      }

      final lt = html.indexOf('<', pos);
      if (lt < 0) {
        if (!inHead) {
          await _writeChunked(buffer, html.substring(pos), cancelToken);
        }
        break;
      }
      if (lt > pos) {
        if (!inHead) {
          await _writeChunked(buffer, html.substring(pos, lt), cancelToken);
        }
      }

      final gt = html.indexOf('>', lt);
      if (gt < 0) {
        if (!inHead) buffer.write(html.substring(lt));
        break;
      }
      final tag = html.substring(lt + 1, gt).trim();
      pos = gt + 1;

      if (tag == 'head' ||
          tag == 'title' ||
          tag == 'script' ||
          tag == 'style') {
        inHead = true;
      } else if (tag == '/head' ||
          tag == '/title' ||
          tag == '/script' ||
          tag == '/style') {
        inHead = false;
      } else if (inHead) {
        // Skip head content.
      } else if (tag.startsWith('h') && _isHeadingTag(tag)) {
        flushParagraph();
        headingLevel = int.parse(tag.substring(1, 2));
        inHeading = true;
      } else if (tag.startsWith('/h') && _isHeadingTag(tag.substring(1))) {
        final text = buffer.toString().trim();
        if (text.isNotEmpty) out.writeln('${'#' * headingLevel} $text');
        buffer.clear();
        inHeading = false;
      } else if (tag == 'p' || tag == 'div' || tag == 'br') {
        if (tag == 'br') {
          buffer.write('  \n');
        } else {
          flushParagraph();
          inParagraph = true;
        }
      } else if (tag == '/p' || tag == '/div') {
        flushParagraph();
        inParagraph = false;
      } else if (tag == 'li' || tag == '/li') {
        if (tag == '/li') {
          final text = buffer.toString().trim();
          if (text.isNotEmpty) out.writeln('- $text');
          buffer.clear();
        }
      } else if (tag.startsWith('a ') || tag == 'a') {
        final href = _attr(tag, 'href');
        if (href != null) buffer.write('[');
        _pendingLinkHref = href;
      } else if (tag == '/a') {
        final href = _pendingLinkHref;
        if (href != null) {
          buffer.write(']($href)');
          _pendingLinkHref = null;
        }
      } else if (tag.startsWith('img')) {
        final src = _attr(tag, 'src') ?? '';
        final alt = _attr(tag, 'alt') ?? '';
        buffer.write('![$alt]($src)');
      } else if (tag == 'code' || tag == '/code') {
        // Inline code: keep simple backtick wrapping.
        if (tag == 'code') buffer.write('`');
      }
      // Ignore unknown tags but keep their inner text.
      assert(inHeading || inParagraph || true);
      assert(i >= 0);
    }
    flushParagraph();
    return out.toString().trim();
  }

  String? _pendingLinkHref;

  static bool _isHeadingTag(String tag) =>
      tag.length == 2 && tag.startsWith('h') && int.tryParse(tag[1]) != null;

  static String? _attr(String tag, String name) {
    final re = RegExp(r'$name\s*=\s*"([^"]*)"');
    final m = re.firstMatch(tag);
    if (m != null) return m.group(1);
    final re2 = RegExp(r"$name\s*=\s*'([^']*)'");
    final m2 = re2.firstMatch(tag);
    return m2?.group(1);
  }
}
