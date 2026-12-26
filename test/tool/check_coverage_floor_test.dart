// Fail-closed coverage-floor enforcement tests (issue #12).
//
// `tool/check_coverage_floor.dart` must pass when measured `lib/` line coverage
// is at or above the floor, and fail closed when the lcov is missing, empty,
// has total == 0, or falls below the floor. The floor is truncated to two
// decimals before comparison (ratchet-only).
import 'dart:io';

import 'package:test/test.dart';

import '../../tool/check_coverage_floor.dart';

/// Minimal lcov fixture: one source file with [total] executable lines and
/// [covered] lines hit.
String _lcov({required int covered, required int total}) =>
    'SF:lib/src/example.dart\nLF:$total\nLH:$covered\nend_of_record\n';

String _floor(double pct) => 'FLOOR_PCT=$pct\n';

void main() {
  late Directory tmp;
  setUp(
    () => tmp = Directory.systemTemp.createTempSync('coverage_floor_test_'),
  );
  tearDown(() => tmp.deleteSync(recursive: true));

  test('passes when coverage is above the floor', () {
    final lcov = File('${tmp.path}/a.info')
      ..writeAsStringSync(_lcov(covered: 90, total: 100));
    final floor = File('${tmp.path}/floor.txt')
      ..writeAsStringSync(_floor(80.0));
    final r = check(lcovPath: lcov.path, floorPath: floor.path);
    expect(r.passed, isTrue);
    expect(r.message, contains('90.00'));
  });

  test('passes when coverage equals the floor (at the floor is ok)', () {
    final lcov = File('${tmp.path}/a.info')
      ..writeAsStringSync(_lcov(covered: 80, total: 100));
    final floor = File('${tmp.path}/floor.txt')
      ..writeAsStringSync(_floor(80.0));
    expect(check(lcovPath: lcov.path, floorPath: floor.path).passed, isTrue);
  });

  test('fails closed when coverage is below the floor', () {
    final lcov = File('${tmp.path}/a.info')
      ..writeAsStringSync(_lcov(covered: 79, total: 100));
    final floor = File('${tmp.path}/floor.txt')
      ..writeAsStringSync(_floor(80.0));
    final r = check(lcovPath: lcov.path, floorPath: floor.path);
    expect(r.passed, isFalse);
    expect(r.message, contains('below'));
  });

  test('truncates current coverage to 2 decimals before comparing', () {
    // 2/3 = 66.666... truncates to 66.66, NOT rounded to 66.67.
    final lcov = File('${tmp.path}/a.info')
      ..writeAsStringSync(_lcov(covered: 2, total: 3));
    final floorAbove = File('${tmp.path}/f1.txt')
      ..writeAsStringSync(_floor(66.67));
    expect(
      check(lcovPath: lcov.path, floorPath: floorAbove.path).passed,
      isFalse,
    );
    final floorAt = File('${tmp.path}/f2.txt')
      ..writeAsStringSync(_floor(66.66));
    expect(check(lcovPath: lcov.path, floorPath: floorAt.path).passed, isTrue);
  });

  test('fails closed when the lcov is missing', () {
    final floor = File('${tmp.path}/floor.txt')
      ..writeAsStringSync(_floor(80.0));
    final r = check(lcovPath: '${tmp.path}/nope.info', floorPath: floor.path);
    expect(r.passed, isFalse);
  });

  test('fails closed when the lcov is empty', () {
    final lcov = File('${tmp.path}/a.info')..writeAsStringSync('');
    final floor = File('${tmp.path}/floor.txt')
      ..writeAsStringSync(_floor(80.0));
    expect(check(lcovPath: lcov.path, floorPath: floor.path).passed, isFalse);
  });

  test('fails closed when the lcov total is zero', () {
    final lcov = File('${tmp.path}/a.info')
      ..writeAsStringSync(_lcov(covered: 0, total: 0));
    final floor = File('${tmp.path}/floor.txt')
      ..writeAsStringSync(_floor(80.0));
    expect(check(lcovPath: lcov.path, floorPath: floor.path).passed, isFalse);
  });

  test('fails closed when the floor file is missing', () {
    final lcov = File('${tmp.path}/a.info')
      ..writeAsStringSync(_lcov(covered: 90, total: 100));
    final r = check(lcovPath: lcov.path, floorPath: '${tmp.path}/nope.txt');
    expect(r.passed, isFalse);
  });

  test('fails closed when the floor has no parseable FLOOR_PCT', () {
    final lcov = File('${tmp.path}/a.info')
      ..writeAsStringSync(_lcov(covered: 90, total: 100));
    final floor = File('${tmp.path}/floor.txt')
      ..writeAsStringSync('# no floor here\n');
    expect(check(lcovPath: lcov.path, floorPath: floor.path).passed, isFalse);
  });
}
