// GENERATED CODE - DO NOT MODIFY BY HAND.
// mainFile: specs/quint/incremental_cache.qnt
// quintVersion: 0.35.1
// irVersion: 0.2
// generatorVersion: 0.1.0
// fingerprint: 3b7a06aeae7e91ab97421a80409aa5a94055e08198d7dd4c019b77c7f726a766
import 'dart:io';

import 'package:qntgen_mbt/qntgen_mbt.dart';
import 'package:test/test.dart';

import './incremental_cache.mbt.g.dart';

void main() {
  test('incremental_cache MBT conformance', () {
    final traceDirectory =
        Platform.environment['QUINT_MBT_TRACE_DIR_INCREMENTAL_CACHE'] ??
        Platform.environment['QUINT_MBT_TRACE_DIR'];
    if (traceDirectory == null || traceDirectory.trim().isEmpty) {
      throw StateError(
        'QUINT_MBT_TRACE_DIR_INCREMENTAL_CACHE or QUINT_MBT_TRACE_DIR must name a directory containing official Quint MBT traces.',
      );
    }
    final allowUncovered =
        false || Platform.environment['QUINT_MBT_ALLOW_UNCOVERED'] == 'true';
    expectMbtConformanceInDirectory(
      Directory(traceDirectory),
      const IncrementalCacheReplayDriver(),
      expectedActions: const {
        'runKey',
        'save',
        'changeInput',
        'crash',
        'resume',
        'buildTemporary',
        'publish',
      },
      requireCoverage: !allowUncovered,
      requireSteps: true,
    );
  });
}
