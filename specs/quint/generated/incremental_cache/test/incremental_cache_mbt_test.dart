// GENERATED CODE - DO NOT MODIFY BY HAND.
// mainFile: specs/quint/incremental_cache.qnt
// quintVersion: 0.35.1
// irVersion: 0.2
// generatorVersion: 0.1.0
// fingerprint: 90436652f0136dff884e5f7053464200137a101e9a9e1f8eba5251275f730af9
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
        'finish',
      },
      requireCoverage: !allowUncovered,
      requireSteps: true,
    );
  });
}
