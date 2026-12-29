// GENERATED CODE - DO NOT MODIFY BY HAND.
// mainFile: specs/quint/sharded_scheduler.qnt
// quintVersion: 0.35.1
// irVersion: 0.2
// generatorVersion: 0.1.0
// fingerprint: 7d42d21aa6544669bef9392c7e1df17c6c6849e4dce37e9646b7945a78168f4a
import '../lib/sharded_scheduler.g.dart';

import 'package:qntgen_mbt/qntgen_mbt.dart' as qnt_mbt;

final class ShardedSchedulerReplayDriver
    implements
        qnt_mbt.ReplayDriver<ShardedSchedulerState, ShardedSchedulerEvent> {
  const ShardedSchedulerReplayDriver();
  @override
  String get modelName => 'sharded_scheduler';
  @override
  Set<String> get stateKeys => const {
    'allShards',
    'phase1',
    'phase2',
    'nextShard1',
    'nextShard2',
    'started1',
    'started2',
    'inFlight1',
    'inFlight2',
    'seen1',
    'seen2',
    'verdict1',
    'verdict2',
    'settled1',
    'settled2',
    'settleCount1',
    'settleCount2',
    'deadline',
    'flightAtDeadline1',
    'flightAtDeadline2',
  };
  @override
  ShardedSchedulerState initial() => const ShardedSchedulerMachine().initial();
  @override
  ShardedSchedulerEvent decodeEvent(qnt_mbt.RecordedAction action) {
    switch (action.name) {
      case 'configure':
        return Configure(
          flag: (() {
            if (action.requirePick('flag') case qnt_mbt.ItfBool(:final value)) {
              return value;
            }
            throw qnt_mbt.MbtProtocolException('Expected boolean.');
          })(),
        );
      case 'beginPrecheck':
        return const BeginPrecheck();
      case 'finishPrecheck':
        return FinishPrecheck(
          skip: (() {
            if (action.requirePick('skip') case qnt_mbt.ItfBool(:final value)) {
              return value;
            }
            throw qnt_mbt.MbtProtocolException('Expected boolean.');
          })(),
        );
      case 'readyWithoutPrecheck':
        return const ReadyWithoutPrecheck();
      case 'startShard':
        return StartShard(
          job: (() {
            if (action.requirePick('job') case qnt_mbt.ItfString(
              :final value,
            )) {
              return value;
            }
            throw qnt_mbt.MbtProtocolException('Expected string.');
          })(),
          shardIndex: (() {
            if (action.requirePick('shardIndex') case qnt_mbt.ItfInt(
              :final value,
            )) {
              return value;
            }
            throw qnt_mbt.MbtProtocolException('Expected integer.');
          })(),
        );
      case 'completeShard':
        return CompleteShard(
          job: (() {
            if (action.requirePick('job') case qnt_mbt.ItfString(
              :final value,
            )) {
              return value;
            }
            throw qnt_mbt.MbtProtocolException('Expected string.');
          })(),
          shardIndex: (() {
            if (action.requirePick('shardIndex') case qnt_mbt.ItfInt(
              :final value,
            )) {
              return value;
            }
            throw qnt_mbt.MbtProtocolException('Expected integer.');
          })(),
          outcome: (() {
            if (action.requirePick('outcome') case qnt_mbt.ItfString(
              :final value,
            )) {
              return value;
            }
            throw qnt_mbt.MbtProtocolException('Expected string.');
          })(),
        );
      case 'stopAtDeadline':
        return const StopAtDeadline();
      default:
        throw qnt_mbt.MbtProtocolException('Unknown action: ${action.name}');
    }
  }

  @override
  qnt_mbt.ReplayResult<ShardedSchedulerState> apply(
    ShardedSchedulerState previous,
    ShardedSchedulerEvent event,
  ) {
    switch (const ShardedSchedulerMachine().reduce(previous, event)) {
      case Applied(:final state):
        return qnt_mbt.ReplayApplied(state);
      case Rejected():
        return const qnt_mbt.ReplayRejected();
    }
  }

  @override
  Map<String, qnt_mbt.ItfValue> snapshot(ShardedSchedulerState actual) => {
    'allShards': qnt_mbt.ItfBool(actual.allShards),
    'phase1': qnt_mbt.ItfString(actual.phase1),
    'phase2': qnt_mbt.ItfString(actual.phase2),
    'nextShard1': qnt_mbt.ItfInt(actual.nextShard1),
    'nextShard2': qnt_mbt.ItfInt(actual.nextShard2),
    'started1': qnt_mbt.ItfInt(actual.started1),
    'started2': qnt_mbt.ItfInt(actual.started2),
    'inFlight1': qnt_mbt.ItfInt(actual.inFlight1),
    'inFlight2': qnt_mbt.ItfInt(actual.inFlight2),
    'seen1': qnt_mbt.ItfInt(actual.seen1),
    'seen2': qnt_mbt.ItfInt(actual.seen2),
    'verdict1': qnt_mbt.ItfString(actual.verdict1),
    'verdict2': qnt_mbt.ItfString(actual.verdict2),
    'settled1': qnt_mbt.ItfBool(actual.settled1),
    'settled2': qnt_mbt.ItfBool(actual.settled2),
    'settleCount1': qnt_mbt.ItfInt(actual.settleCount1),
    'settleCount2': qnt_mbt.ItfInt(actual.settleCount2),
    'deadline': qnt_mbt.ItfBool(actual.deadline),
    'flightAtDeadline1': qnt_mbt.ItfInt(actual.flightAtDeadline1),
    'flightAtDeadline2': qnt_mbt.ItfInt(actual.flightAtDeadline2),
  };
}
