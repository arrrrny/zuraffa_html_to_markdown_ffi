// Regression tests for the `normalize_floor` fix in scripts/check_coverage.sh
// (issue #25).
//
// The bug: `normalize_floor` ran a BRE `sed` expression containing `\?`, which
// BSD `sed` (macOS) matches literally, so the FLOOR_PCT= extraction returned
// empty and the gate exited 2; the loose pattern also accepted a malformed
// dot-only floor such as `FLOOR_PCT=.` (printed "." and passed it through).
//
// These tests extract the real `normalize_floor` function from the script and
// run it in a real bash subprocess against real inputs — no stubs, no fakes.
import 'dart:io';

import 'package:test/test.dart';

/// The package root: walk up from the current directory to the nearest
/// pubspec.yaml (the cwd when `dart test` runs the package's tests).
Directory _repoRoot() {
  var dir = Directory.current;
  while (true) {
    if (File('${dir.path}/pubspec.yaml').existsSync()) return dir;
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('no pubspec.yaml found above ${Directory.current.path}');
    }
    dir = parent;
  }
}

/// Extracts the `normalize_floor` function definition from
/// scripts/check_coverage.sh and runs it against [raw] in a bash subprocess.
/// Returns the raw ProcessResult (stdout/exitCode of `normalize_floor "$raw"`).
ProcessResult _normalizeFloor(String raw) {
  final script = File('${_repoRoot().path}/scripts/check_coverage.sh');
  expect(
    script.existsSync(),
    isTrue,
    reason: 'scripts/check_coverage.sh missing',
  );
  final lines = script.readAsLinesSync();
  final start = lines.indexWhere((l) => l.trim() == 'normalize_floor() {');
  expect(start, greaterThanOrEqualTo(0), reason: 'normalize_floor() not found');
  final body = <String>[];
  for (var i = start; i < lines.length; i++) {
    body.add(lines[i]);
    if (lines[i] == '}') break;
  }
  final driver =
      '${body.join('\n')}\nnormalize_floor "'
      r'$1'
      '"\n';
  return Process.runSync('bash', ['-c', driver, 'normalize_floor', raw]);
}

void main() {
  test('extracts the floor from the committed coverage-floor.txt (62.20)', () {
    final floorFile = File('${_repoRoot().path}/coverage-floor.txt');
    expect(
      floorFile.existsSync(),
      isTrue,
      reason: 'coverage-floor.txt missing',
    );
    final ProcessResult r = _normalizeFloor(floorFile.readAsStringSync());
    expect(r.exitCode, 0, reason: 'stderr: ${r.stderr}');
    expect((r.stdout as String).trim(), '62.20');
  });

  test('passes a bare integer through unchanged', () {
    final ProcessResult r = _normalizeFloor('80');
    expect(r.exitCode, 0);
    expect((r.stdout as String).trim(), '80');
  });

  test('passes a bare decimal through unchanged', () {
    final ProcessResult r = _normalizeFloor('62.20');
    expect(r.exitCode, 0);
    expect((r.stdout as String).trim(), '62.20');
  });

  test('rejects a malformed FLOOR_PCT= (empty value) with a non-zero exit', () {
    final ProcessResult r = _normalizeFloor('FLOOR_PCT=\n');
    expect(r.exitCode, isNot(0));
  });

  test(
    'rejects a malformed FLOOR_PCT=. (dot-only value) with a non-zero exit',
    () {
      final ProcessResult r = _normalizeFloor('FLOOR_PCT=.\n');
      expect(r.exitCode, isNot(0));
    },
  );

  test('rejects a non-numeric FLOOR_PCT=abc with a non-zero exit', () {
    final ProcessResult r = _normalizeFloor('FLOOR_PCT=abc\n');
    expect(r.exitCode, isNot(0));
  });

  test('parses FLOOR_PCT=100.5 deterministically', () {
    final ProcessResult r = _normalizeFloor('FLOOR_PCT=100.5\n');
    expect(r.exitCode, 0);
    expect((r.stdout as String).trim(), '100.5');
  });

  test('parses FLOOR_PCT=0 deterministically', () {
    final ProcessResult r = _normalizeFloor('FLOOR_PCT=0\n');
    expect(r.exitCode, 0);
    expect((r.stdout as String).trim(), '0');
  });

  test('bash -n accepts scripts/check_coverage.sh', () {
    final r = Process.runSync('bash', [
      '-n',
      '${_repoRoot().path}/scripts/check_coverage.sh',
    ]);
    expect(r.exitCode, 0, reason: 'stderr: ${r.stderr}');
  });
}
