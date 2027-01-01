// Fail-closed coverage-floor enforcement (issue #12).
//
// Compares the line coverage recorded in an lcov file (produced by
// `coverage:format_coverage --report-on=lib`) against the ratcheted floor in
// `coverage-floor.txt`. Exits non-zero — failing closed — when the lcov is
// missing, empty, has zero executable lines, carries a corrupt/negative or
// impossible (covered > total) LF:/LH: entry, or falls below the floor; and
// when the floor is missing, unparseable, non-finite, or outside [0, 100].
// Coverage is compared in exact integer hundredths (issue #26), matching how
// the floor was measured.
import 'dart:io';

/// The result of evaluating one coverage file against the floor.
class CoverageCheckResult {
  /// Builds a result; [passed] is false for every fail-closed condition.
  const CoverageCheckResult({required this.passed, required this.message});

  /// Whether the measured coverage meets the floor.
  final bool passed;

  /// Human-readable outcome, including the percentages when both parse.
  final String message;
}

/// Reads the enforced floor (`FLOOR_PCT=<double>`) from [floorPath].
/// Returns null when the file is missing or has no parseable `FLOOR_PCT` in
/// [0, 100] — a non-finite or out-of-bounds floor fails closed.
double? _readFloor(String floorPath) {
  final file = File(floorPath);
  if (!file.existsSync()) return null;
  for (final line in file.readAsLinesSync()) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('FLOOR_PCT=')) continue;
    final value = double.tryParse(trimmed.substring('FLOOR_PCT='.length));
    if (value != null && value.isFinite && value >= 0 && value <= 100) {
      return value;
    }
  }
  return null;
}

/// Sums executable lines found (`LF`) and lines hit (`LH`) across an lcov
/// file. Returns null when the file is missing or empty, any `LF:`/`LH:` entry
/// is unparseable or negative, or `covered > total` — all fail closed.
({int covered, int total})? _readCoverage(String lcovPath) {
  final file = File(lcovPath);
  if (!file.existsSync()) return null;
  final contents = file.readAsStringSync();
  if (contents.trim().isEmpty) return null;
  var total = 0;
  var covered = 0;
  for (final line in contents.split('\n')) {
    if (line.startsWith('LF:')) {
      final parsed = int.tryParse(line.substring(3).trim());
      if (parsed == null || parsed < 0) return null;
      total += parsed;
    } else if (line.startsWith('LH:')) {
      final parsed = int.tryParse(line.substring(3).trim());
      if (parsed == null || parsed < 0) return null;
      covered += parsed;
    }
  }
  if (covered > total) return null;
  return (covered: covered, total: total);
}

/// Evaluates [lcovPath] against the floor in [floorPath]. Fails closed (returns
/// a result with [CoverageCheckResult.passed] false) when the lcov is missing,
/// empty, or corrupt (unparseable/negative/impossible LF:/LH: entries), its
/// total is zero, the floor is missing/unparseable/non-finite/out-of-bounds,
/// or the coverage — compared in exact integer hundredths — is below the floor.
CoverageCheckResult check({
  required String lcovPath,
  required String floorPath,
}) {
  final floor = _readFloor(floorPath);
  if (floor == null) {
    return CoverageCheckResult(
      passed: false,
      message: 'coverage floor: missing or unparseable FLOOR_PCT in $floorPath',
    );
  }
  final coverage = _readCoverage(lcovPath);
  if (coverage == null) {
    return CoverageCheckResult(
      passed: false,
      message: 'coverage: missing, empty, or corrupt lcov file $lcovPath',
    );
  }
  if (coverage.total == 0) {
    return CoverageCheckResult(
      passed: false,
      message: 'coverage: lcov $lcovPath has total == 0 executable lines',
    );
  }
  // Integer hundredths: 57/100 is exactly 5700, not 5699.999… truncated.
  final currentHundredths = (coverage.covered * 10000) ~/ coverage.total;
  final current = currentHundredths / 100;
  final floorHundredths = (floor * 100).round();
  if (currentHundredths < floorHundredths || current < floor) {
    return CoverageCheckResult(
      passed: false,
      message:
          'coverage ${current.toStringAsFixed(2)}% '
          '(${coverage.covered}/${coverage.total}) is below floor '
          '${floor.toStringAsFixed(2)}%',
    );
  }
  return CoverageCheckResult(
    passed: true,
    message:
        'coverage ${current.toStringAsFixed(2)}% '
        '(${coverage.covered}/${coverage.total}) meets floor '
        '${floor.toStringAsFixed(2)}%',
  );
}

/// Entry point: runs [check] against the default paths (or `--lcov` / `--floor`
/// overrides) and exits non-zero when the floor is not met.
void main(List<String> args) {
  var lcovPath = 'coverage/lcov.info';
  var floorPath = 'coverage-floor.txt';
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--lcov' || arg == '--floor') {
      if (i + 1 >= args.length) {
        stderr.writeln('$arg requires a value');
        exit(2);
      }
      final value = args[++i];
      if (arg == '--lcov') {
        lcovPath = value;
      } else {
        floorPath = value;
      }
    } else if (arg == '--help' || arg == '-h') {
      stdout.writeln(
        'Usage: dart run tool/check_coverage_floor.dart '
        '--lcov <path> --floor <path>\n'
        'Defaults: --lcov coverage/lcov.info --floor coverage-floor.txt',
      );
      exit(0);
    } else {
      stderr.writeln('unknown argument: $arg');
      exit(2);
    }
  }
  final result = check(lcovPath: lcovPath, floorPath: floorPath);
  stdout.writeln(result.message);
  exit(result.passed ? 0 : 1);
}
