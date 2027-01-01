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
    RangeError.checkNotNegative(callsBeforeCrash, 'callsBeforeCrash');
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
    final result = await _convert(id, request, context);
    if (result.isOk) {
      _crashCalls++;
    }
    return result;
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
    // Elements whose text must not reach the markdown (head, title, script,
    // style). Push on open, pop matching on close; self-closing/stray closes
    // do not push. A stack (not one bool) keeps a `</title>` inside `<head>`
    // from un-skipping the rest of the head.
    final skipStack = <String>[];
    var headingLevel = 1;
    var headingOpen = false;
    // Nested links: a stack, so a nested `<a>` does not drop the outer href.
    final linkStack = <String?>[];
    // Nested inline code: a depth counter, so a stray or repeated `</code>`
    // writes no backtick and a nested pair stays balanced.
    var codeDepth = 0;
    // Unclosed list items: flush the open bullet on the next `<li>`, on
    // `</li>`, on `</ul>`/`</ol>`, and at EOF.
    var inListItem = false;
    var pos = 0;

    String? takeBuffer() {
      final text = buffer.toString().trim();
      buffer.clear();
      return text.isEmpty ? null : text;
    }

    void flushParagraph() {
      final text = takeBuffer();
      if (text != null) out.writeln(text);
    }

    void flushHeading() {
      if (!headingOpen) return;
      final text = takeBuffer();
      if (text != null) out.writeln('${'#' * headingLevel} $text');
      headingOpen = false;
    }

    void flushListItem() {
      if (!inListItem) return;
      final text = takeBuffer();
      if (text != null) out.writeln('- $text');
      inListItem = false;
    }

    void closeOpenLinks() {
      while (linkStack.isNotEmpty) {
        final href = linkStack.last;
        // Drop trailing whitespace so the close attaches to the link text
        // (an unclosed link followed by a newline before a block boundary
        // would otherwise split the link across lines).
        final trimmed = buffer.toString().replaceAll(RegExp(r'\s+$'), '');
        buffer
          ..clear()
          ..write(trimmed);
        if (href != null) buffer.write(']($href)');
        linkStack.removeLast();
      }
    }

    void flushBlock() {
      closeOpenLinks();
      if (headingOpen) {
        flushHeading();
      } else {
        flushParagraph();
      }
    }

    while (pos < html.length) {
      context.throwIfCancelled();
      if (chunkDelay > Duration.zero) {
        await Future<void>.delayed(chunkDelay);
        context.throwIfCancelled();
      }

      final lt = html.indexOf('<', pos);
      if (lt < 0) {
        if (skipStack.isEmpty) {
          await _writeChunked(buffer, html.substring(pos), context);
        }
        break;
      }
      if (lt > pos) {
        if (skipStack.isEmpty) {
          await _writeChunked(buffer, html.substring(pos, lt), context);
        }
      }

      // Skip an HTML comment wholesale; a `>` inside it is not a tag close.
      if (html.startsWith('<!--', lt)) {
        final end = html.indexOf('-->', lt + 4);
        pos = end < 0 ? html.length : end + 3;
        continue;
      }

      // Find the tag's closing '>', ignoring '>' inside single/double quotes
      // (so `title="1 > 0"` does not truncate the tag early).
      var gt = -1;
      var quote = '';
      for (var i = lt + 1; i < html.length; i++) {
        final c = html[i];
        if (quote.isNotEmpty) {
          if (c == quote) quote = '';
        } else if (c == '"' || c == '\'') {
          quote = c;
        } else if (c == '>') {
          gt = i;
          break;
        }
      }
      if (gt < 0) {
        if (skipStack.isEmpty) buffer.write(html.substring(lt));
        break;
      }
      final raw = html.substring(lt + 1, gt).trim();
      pos = gt + 1;

      final isClosing = raw.startsWith('/');
      var body = isClosing ? raw.substring(1) : raw;
      final isSelfClosing = body.endsWith('/');
      if (isSelfClosing) body = body.substring(0, body.length - 1);
      final spaceIdx = body.indexOf(RegExp(r'\s'));
      final name = (spaceIdx < 0 ? body : body.substring(0, spaceIdx))
          .toLowerCase();

      // Skip elements: push on a non-self-closing open, pop a matching close
      // (unwinding to it); `<head/>` and stray closes do not push.
      if (name == 'head' ||
          name == 'title' ||
          name == 'script' ||
          name == 'style') {
        if (isClosing) {
          final idx = skipStack.lastIndexOf(name);
          if (idx >= 0) skipStack.removeRange(idx, skipStack.length);
        } else if (!isSelfClosing) {
          skipStack.add(name);
        }
        continue;
      }

      // Inside a skipped element: ignore tags and text entirely.
      if (skipStack.isNotEmpty) continue;

      if (isClosing) {
        if (_isHeadingTag(name)) {
          final text = takeBuffer();
          if (text != null) out.writeln('${'#' * headingLevel} $text');
          headingOpen = false;
        } else if (name == 'li') {
          flushListItem();
        } else if (name == 'ul' || name == 'ol') {
          flushListItem();
        } else if (name == 'a') {
          if (linkStack.isNotEmpty) {
            final href = linkStack.last;
            if (href != null) buffer.write(']($href)');
            linkStack.removeLast();
          }
        } else if (name == 'code') {
          if (codeDepth > 0) {
            buffer.write('`');
            codeDepth--;
          }
        } else if (name == 'p' || name == 'div') {
          flushBlock();
        }
      } else {
        if (_isHeadingTag(name)) {
          flushBlock();
          headingLevel = int.parse(name[1]);
          headingOpen = true;
        } else if (name == 'p' || name == 'div') {
          flushBlock();
        } else if (name == 'li') {
          closeOpenLinks();
          if (inListItem) {
            flushListItem();
          } else {
            flushBlock();
          }
          inListItem = true;
        } else if (name == 'ul' || name == 'ol') {
          flushBlock();
        } else if (name == 'a') {
          final href = _attr(body, 'href');
          linkStack.add(href);
          if (href != null) buffer.write('[');
        } else if (name == 'img') {
          final src = _attr(body, 'src') ?? '';
          final alt = _attr(body, 'alt') ?? '';
          buffer.write('![$alt]($src)');
        } else if (name == 'code') {
          buffer.write('`');
          codeDepth++;
        } else if (name == 'br') {
          buffer.write('  \n');
        }
      }
      // Ignore unknown tags but keep their inner text.
    }
    if (inListItem) flushListItem();
    flushBlock();
    return out.toString().trim();
  }

  static bool _isHeadingTag(String tag) =>
      tag.length == 2 && tag.startsWith('h') && '123456'.contains(tag[1]);

  static String? _attr(String tag, String name) {
    // Word/whitespace boundary before the name so `data-href`/`data-src`/
    // `data-alt` never match; case-insensitive so `HREF=` works.
    final re = RegExp(
      "(?:^|\\s)${RegExp.escape(name)}\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')",
      caseSensitive: false,
    );
    final m = re.firstMatch(tag);
    return m?.group(1) ?? m?.group(2);
  }
}
