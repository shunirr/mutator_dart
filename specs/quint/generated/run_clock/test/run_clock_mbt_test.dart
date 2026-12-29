// GENERATED CODE - DO NOT MODIFY BY HAND.
// mainFile: specs/quint/run_clock.qnt
// quintVersion: 0.35.1
// irVersion: 0.2
// generatorVersion: 0.1.0
// fingerprint: 380471d67c2110f083a7e7109b9ec8f61d5d44f149e415838c0facaf805e003d
import 'dart:io';

import 'package:qntgen_mbt/qntgen_mbt.dart';
import 'package:test/test.dart';

import './run_clock.mbt.g.dart';

void main() {
  test('run_clock MBT conformance', () {
    final traceDirectory =
        Platform.environment['QUINT_MBT_TRACE_DIR_RUN_CLOCK'] ??
        Platform.environment['QUINT_MBT_TRACE_DIR'];
    if (traceDirectory == null || traceDirectory.trim().isEmpty) {
      throw StateError(
        'QUINT_MBT_TRACE_DIR_RUN_CLOCK or QUINT_MBT_TRACE_DIR must name a directory containing official Quint MBT traces.',
      );
    }
    final allowUncovered =
        false || Platform.environment['QUINT_MBT_ALLOW_UNCOVERED'] == 'true';
    expectMbtConformanceInDirectory(
      Directory(traceDirectory),
      const RunClockReplayDriver(),
      expectedActions: const {
        'configure',
        'loadFile',
        'finishFile',
        'progress',
        'tickLoading',
        'tickExecuting',
      },
      requireCoverage: !allowUncovered,
      requireSteps: true,
    );
  });
}
