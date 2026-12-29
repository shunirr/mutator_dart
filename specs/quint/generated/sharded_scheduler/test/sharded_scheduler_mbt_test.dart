// GENERATED CODE - DO NOT MODIFY BY HAND.
// mainFile: specs/quint/sharded_scheduler.qnt
// quintVersion: 0.35.1
// irVersion: 0.2
// generatorVersion: 0.1.0
// fingerprint: 74c96370a533897520172a7426b7ac870bdffe924ce2ef1af70f390536bc922f
import 'dart:io';

import 'package:qntgen_mbt/qntgen_mbt.dart';
import 'package:test/test.dart';

import './sharded_scheduler.mbt.g.dart';

void main() {
  test('sharded_scheduler MBT conformance', () {
    final traceDirectory =
        Platform.environment['QUINT_MBT_TRACE_DIR_SHARDED_SCHEDULER'] ??
        Platform.environment['QUINT_MBT_TRACE_DIR'];
    if (traceDirectory == null || traceDirectory.trim().isEmpty) {
      throw StateError(
        'QUINT_MBT_TRACE_DIR_SHARDED_SCHEDULER or QUINT_MBT_TRACE_DIR must name a directory containing official Quint MBT traces.',
      );
    }
    final allowUncovered =
        false || Platform.environment['QUINT_MBT_ALLOW_UNCOVERED'] == 'true';
    expectMbtConformanceInDirectory(
      Directory(traceDirectory),
      const ShardedSchedulerReplayDriver(),
      expectedActions: const {
        'configure',
        'beginPrecheck',
        'finishPrecheck',
        'readyWithoutPrecheck',
        'startShard',
        'completeShard',
        'stopAtDeadline',
      },
      requireCoverage: !allowUncovered,
      requireSteps: true,
    );
  });
}
