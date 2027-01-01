/// Internal mapping from markdown-conversion conditions to the v8
/// [AppFailure] taxonomy (v8 migration issue #4).
///
/// Not exported: callers branch on the typed failure the port returns, never
/// on these constructor helpers.
library;

import 'package:zuraffa_core/zuraffa_core.dart';

/// The input exceeded the configured per-request byte limit.
AppFailure markdownInputTooLargeFailure({
  required String id,
  required int inputBytes,
  required int limitBytes,
}) => AppFailure.boundaryViolation(
  message:
      'Input of $inputBytes bytes exceeds the limit of $limitBytes '
      '(call "$id").',
  code: 'markdown_input_too_large',
  violations: [
    FieldViolation(
      path: '/html',
      expected: '<= $limitBytes bytes',
      actual: '$inputBytes bytes',
    ),
  ],
);

/// The configured per-request byte limit is negative.
AppFailure markdownInvalidMaxInputBytesFailure({
  required String id,
  required int limitBytes,
}) => AppFailure.boundaryViolation(
  message:
      'maxInputBytes must be non-negative, got $limitBytes '
      '(call "$id").',
  code: 'markdown_invalid_limit',
  violations: [
    FieldViolation(
      path: '/maxInputBytes',
      expected: '>= 0',
      actual: '$limitBytes',
    ),
  ],
);

/// The HTML could not be parsed or converted.
AppFailure markdownConversionFailure({required String id, String? detail}) =>
    AppFailure.unexpected(
      message: detail ?? 'Markdown conversion failed for "$id".',
      code: 'markdown_conversion',
    );

/// No native markdown backend is available on this host, or it failed to load.
AppFailure markdownNativeUnavailableFailure({
  required String message,
  String? id,
}) => AppFailure.unexpected(
  message: id == null ? message : '$message (call "$id")',
  code: 'markdown_native_unavailable',
);
