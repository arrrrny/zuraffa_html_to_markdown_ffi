/// The pure-Dart mock markdown conversion port (issue #1, ZHM-V8-000;
/// v8 migration issue #4).
///
/// Converts HTML to Markdown with **no native library and no download**, so
/// contract tests and a scraper consumer's unit tests run offline. The mock is
/// deterministic: it implements the small HTML subset a scraper page uses
/// (headings, paragraphs, links, images, lists, code) and is driven by a
/// [MockMarkdownScenario] for the failing / corrupt-boundary / crash-after
/// scenarios the v8 mock contract names.
///
/// Mock evidence does not substitute for named production/visual verification
/// on a real platform adapter — see `doc/migration.md`.
library;

import 'dart:async';

import 'package:zuraffa_core/zuraffa_core.dart';

import 'markdown_conversion_port.dart';
import 'markdown_conversion_request.dart';
import 'markdown_conversion_result.dart';
import 'markdown_failures.dart';

/// The scenario a [MockMarkdownConversionPort] replays.
enum MockMarkdownScenario {
  /// A well-formed conversion.
  nominal,

  /// Every conversion fails.
  failing,

  /// Every conversion fails as malformed boundary input.
  corruptBoundary,

  /// The backend crashes after [MockMarkdownConversionPort.callsBeforeCrash]
  /// successful calls.
  crashAfter,
}

/// A deterministic, native-free [MarkdownConversionPort].
class MockMarkdownConversionPort extends MarkdownConversionPort {
  /// Creates a mock port.
  ///
  /// [scenario] selects the scenario the mock replays. [callsBeforeCrash] is
  /// the number of successful conversions before [MockMarkdownScenario
  /// .crashAfter] starts failing. [maxInputBytes] bounds accepted input.
  /// [chunkDelay] slows conversion so a cancellation test can abort
  /// mid-flight.
  MockMarkdownConversionPort({
    this.scenario = MockMarkdownScenario.nominal,
    this.callsBeforeCrash = 0,
    this.maxInputBytes = MarkdownConversionRequest.defaultMaxInputBytes,
    this.chunkDelay = Duration.zero,
  }) {
    RangeError.checkNotNegative(maxInputBytes, 'maxInputBytes');
  }

  /// The scenario this mock replays.
  final MockMarkdownScenario scenario;

  /// Successful calls before [MockMarkdownScenario.crashAfter] fails.
  final int callsBeforeCrash;

  /// The per-request input limit.
  final int maxInputBytes;

  /// An artificial per-step delay, used to exercise cancellation.
  final Duration chunkDelay;

  int _crashCalls = 0;

  @override
  Future<Result<bool, AppFailure>> isSupported(ZfaContext context) async =>
      const Ok<bool, AppFailure>(true);

  @override
  Future<Result<MarkdownConversionResult, AppFailure>> convert({
    required String id,
    required String html,
    int? maxInputBytes,
    required ZfaContext context,
  }) async {
    try {
      context.throwIfCancelled();
      final request = MarkdownConversionRequest(
        html: html,
        maxInputBytes: maxInputBytes,
      );
      return await switch (scenario) {
        MockMarkdownScenario.nominal => _convert(id, request, context),
        MockMarkdownScenario.failing => Err(
          markdownConversionFailure(
            id: id,
            detail: 'Mock failing scenario: conversion failed.',
          ),
        ),
        MockMarkdownScenario.corruptBoundary => Err(
          markdownConversionFailure(
            id: id,
            detail: 'Mock corrupt-boundary scenario: malformed input.',
          ),
        ),
        MockMarkdownScenario.crashAfter => _crashAfter(id, request, context),
      };
    } on ZfaContextAbortedException catch (e) {
      return Err(e.failure);
    }
  }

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

  Future<Result<MarkdownConversionResult, AppFailure>> _convert(
    String id,
    MarkdownConversionRequest request,
    ZfaContext context,
  ) async {
    try {
      context.throwIfCancelled();

      final effectiveLimit = request.maxInputBytes ?? maxInputBytes;
      if (effectiveLimit < 0) {
        return Err(
          markdownInvalidMaxInputBytesFailure(
            id: id,
            limitBytes: effectiveLimit,
          ),
        );
      }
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

      final markdown = await _render(request.html, context);
      return Ok(MarkdownConversionResult(markdown: markdown, id: id));
    } on ZfaContextAbortedException catch (e) {
      return Err(e.failure);
    } catch (error, stackTrace) {
      return Err(AppFailure.from(error, stackTrace));
    }
  }

  /// Writes [text] to [buffer] in small chunks, honoring cancellation and
  /// [chunkDelay] between chunks so a mid-conversion cancel is responsive even
  /// for a single large text node.
  Future<void> _writeChunked(
    StringBuffer buffer,
    String text,
    ZfaContext context,
  ) async {
    const chunk = 16;
    for (var i = 0; i < text.length; i += chunk) {
      context.throwIfCancelled();
      if (chunkDelay > Duration.zero) {
        await Future<void>.delayed(chunkDelay);
        context.throwIfCancelled();
      }
      buffer.write(text.substring(i, (i + chunk).clamp(0, text.length)));
    }
  }

  Future<String> _render(String html, ZfaContext context) async {
    final out = StringBuffer();
    final buffer = StringBuffer();
    var inHead = false;
    var headingLevel = 1;

    void flushParagraph() {
      final text = buffer.toString().trim();
      if (text.isNotEmpty) out.writeln(text);
      buffer.clear();
    }

    String? pendingLinkHref;
    var inCode = false;
    var pos = 0;
    while (pos < html.length) {
      context.throwIfCancelled();
      if (chunkDelay > Duration.zero) {
        await Future<void>.delayed(chunkDelay);
        context.throwIfCancelled();
      }

      final lt = html.indexOf('<', pos);
      if (lt < 0) {
        if (!inHead) {
          await _writeChunked(buffer, html.substring(pos), context);
        }
        break;
      }
      if (lt > pos) {
        if (!inHead) {
          await _writeChunked(buffer, html.substring(pos, lt), context);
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
      } else if (tag.startsWith('/h') && _isHeadingTag(tag.substring(1))) {
        final text = buffer.toString().trim();
        if (text.isNotEmpty) out.writeln('${'#' * headingLevel} $text');
        buffer.clear();
      } else if (tag == 'p' || tag == 'div' || tag == 'br') {
        if (tag == 'br') {
          buffer.write('  \n');
        } else {
          flushParagraph();
        }
      } else if (tag == '/p' || tag == '/div') {
        flushParagraph();
      } else if (tag == 'li' || tag == '/li') {
        if (tag == '/li') {
          final text = buffer.toString().trim();
          if (text.isNotEmpty) out.writeln('- $text');
          buffer.clear();
        }
      } else if (tag.startsWith('a ') || tag == 'a') {
        final href = _attr(tag, 'href');
        if (href != null) buffer.write('[');
        pendingLinkHref = href;
      } else if (tag == '/a') {
        final href = pendingLinkHref;
        if (href != null) {
          buffer.write(']($href)');
          pendingLinkHref = null;
        }
      } else if (tag.startsWith('img')) {
        final src = _attr(tag, 'src') ?? '';
        final alt = _attr(tag, 'alt') ?? '';
        buffer.write('![$alt]($src)');
      } else if (tag == 'code' || tag.startsWith('code ')) {
        // Inline code: the opening tag writes a backtick and remembers that a
        // close is owed; a stray `</code>` writes nothing.
        buffer.write('`');
        inCode = true;
      } else if (tag == '/code') {
        if (inCode) {
          buffer.write('`');
          inCode = false;
        }
      }
      // Ignore unknown tags but keep their inner text.
    }
    flushParagraph();
    return out.toString().trim();
  }

  static bool _isHeadingTag(String tag) =>
      tag.length == 2 && tag.startsWith('h') && int.tryParse(tag[1]) != null;

  static String? _attr(String tag, String name) {
    final re = RegExp('$name\\s*=\\s*"([^"]*)"');
    final m = re.firstMatch(tag);
    if (m != null) return m.group(1);
    final re2 = RegExp("$name\\s*=\\s*'([^']*)'");
    final m2 = re2.firstMatch(tag);
    return m2?.group(1);
  }
}
