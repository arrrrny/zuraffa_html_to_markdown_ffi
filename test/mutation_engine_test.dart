// Guards the mutation gate's engine dependency (issue #9).
//
// `zuraffa_mutation_gate` 0.18.x sweeps with `dart run zuraffa_mutation_test`,
// the maintained fork that superseded `mutation_test`. The fleet's
// mono-version alignment bumped the gate to ^0.18.2 but left the legacy engine
// declared, so the `100% mutation gate` CI job died before sweeping a single
// mutant with `Could not find package zuraffa_mutation_test`. The gate and its
// engine must move together; this test fails the `dart` job the moment they
// drift apart again.
import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('the mutation gate and its engine are declared together', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(
      pubspec,
      matches(RegExp(r'^  zuraffa_mutation_gate: ', multiLine: true)),
      reason: 'the gate is the CI job that grades the mutation sweep',
    );
    expect(
      pubspec,
      matches(RegExp(r'^  zuraffa_mutation_test: ', multiLine: true)),
      reason: 'zuraffa_mutation_gate 0.18.x sweeps with zuraffa_mutation_test',
    );
    expect(
      pubspec,
      isNot(matches(RegExp(r'^  mutation_test: ', multiLine: true))),
      reason: 'the legacy engine the gate no longer runs must not come back',
    );
  });
}
