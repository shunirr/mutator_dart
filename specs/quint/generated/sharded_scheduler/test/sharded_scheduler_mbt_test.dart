// GENERATED CODE - DO NOT MODIFY BY HAND.
// mainFile: specs/quint/sharded_scheduler.qnt
// quintVersion: 0.35.1
// irVersion: 0.2
// generatorVersion: 0.1.0
// fingerprint: 7d42d21aa6544669bef9392c7e1df17c6c6849e4dce37e9646b7945a78168f4a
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
