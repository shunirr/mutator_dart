// GENERATED CODE - DO NOT MODIFY BY HAND.
// mainFile: specs/quint/incremental_cache.qnt
// quintVersion: 0.35.1
// irVersion: 0.2
// generatorVersion: 0.1.0
// fingerprint: 90436652f0136dff884e5f7053464200137a101e9a9e1f8eba5251275f730af9
import '../lib/incremental_cache.g.dart';

import 'package:qntgen_mbt/qntgen_mbt.dart' as qnt_mbt;

final class IncrementalCacheReplayDriver
    implements
        qnt_mbt.ReplayDriver<IncrementalCacheState, IncrementalCacheEvent> {
  const IncrementalCacheReplayDriver();
  @override
  String get modelName => 'incremental_cache';
  @override
  Set<String> get stateKeys => const {
    'promoted1',
    'promoted2',
    'awaitingFinish',
    'inputVersion',
    'stored1v1',
    'stored1v2',
    'stored2v1',
    'stored2v2',
    'result1',
    'result2',
    'reused1',
    'reused2',
    'temporary1',
    'temporary2',
    'snapshot1',
    'snapshot2',
    'snapshotInput',
    'crashed',
    'resumed',
  };
  @override
  IncrementalCacheState initial() => const IncrementalCacheMachine().initial();
  @override
  IncrementalCacheEvent decodeEvent(qnt_mbt.RecordedAction action) {
    switch (action.name) {
      case 'runKey':
        return RunKey(
          key: (() {
            if (action.requirePick('key') case qnt_mbt.ItfString(
              :final value,
            )) {
              return value;
            }
            throw qnt_mbt.MbtProtocolException('Expected string.');
          })(),
        );
      case 'save':
        return Save(
          key: (() {
            if (action.requirePick('key') case qnt_mbt.ItfString(
              :final value,
            )) {
              return value;
            }
            throw qnt_mbt.MbtProtocolException('Expected string.');
          })(),
        );
      case 'changeInput':
        return ChangeInput(
          version: (() {
            if (action.requirePick('version') case qnt_mbt.ItfString(
              :final value,
            )) {
              return value;
            }
            throw qnt_mbt.MbtProtocolException('Expected string.');
          })(),
        );
      case 'crash':
        return const Crash();
      case 'resume':
        return const Resume();
      case 'buildTemporary':
        return const BuildTemporary();
      case 'publish':
        return const Publish();
      case 'finish':
        return const Finish();
      default:
        throw qnt_mbt.MbtProtocolException('Unknown action: ${action.name}');
    }
  }

  @override
  qnt_mbt.ReplayResult<IncrementalCacheState> apply(
    IncrementalCacheState previous,
    IncrementalCacheEvent event,
  ) {
    switch (const IncrementalCacheMachine().reduce(previous, event)) {
      case Applied(:final state):
        return qnt_mbt.ReplayApplied(state);
      case Rejected():
        return const qnt_mbt.ReplayRejected();
    }
  }

  @override
  Map<String, qnt_mbt.ItfValue> snapshot(IncrementalCacheState actual) => {
    'promoted1': qnt_mbt.ItfBool(actual.promoted1),
    'promoted2': qnt_mbt.ItfBool(actual.promoted2),
    'awaitingFinish': qnt_mbt.ItfBool(actual.awaitingFinish),
    'inputVersion': qnt_mbt.ItfString(actual.inputVersion),
    'stored1v1': qnt_mbt.ItfString(actual.stored1v1),
    'stored1v2': qnt_mbt.ItfString(actual.stored1v2),
    'stored2v1': qnt_mbt.ItfString(actual.stored2v1),
    'stored2v2': qnt_mbt.ItfString(actual.stored2v2),
    'result1': qnt_mbt.ItfString(actual.result1),
    'result2': qnt_mbt.ItfString(actual.result2),
    'reused1': qnt_mbt.ItfBool(actual.reused1),
    'reused2': qnt_mbt.ItfBool(actual.reused2),
    'temporary1': qnt_mbt.ItfString(actual.temporary1),
    'temporary2': qnt_mbt.ItfString(actual.temporary2),
    'snapshot1': qnt_mbt.ItfString(actual.snapshot1),
    'snapshot2': qnt_mbt.ItfString(actual.snapshot2),
    'snapshotInput': qnt_mbt.ItfString(actual.snapshotInput),
    'crashed': qnt_mbt.ItfBool(actual.crashed),
    'resumed': qnt_mbt.ItfBool(actual.resumed),
  };
}
