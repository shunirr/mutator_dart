// GENERATED CODE - DO NOT MODIFY BY HAND.
// mainFile: specs/quint/run_clock.qnt
// quintVersion: 0.35.1
// irVersion: 0.2
// generatorVersion: 0.1.0
// fingerprint: 380471d67c2110f083a7e7109b9ec8f61d5d44f149e415838c0facaf805e003d
import '../lib/run_clock.g.dart';

import 'package:qntgen_mbt/qntgen_mbt.dart' as qnt_mbt;

final class RunClockReplayDriver
    implements qnt_mbt.ReplayDriver<RunClockState, RunClockEvent> {
  const RunClockReplayDriver();
  @override
  String get modelName => 'run_clock';
  @override
  Set<String> get stateKeys => const {
    'countLoading',
    'loading',
    'activeFiles',
    'endedFiles',
    'remaining',
    'stallRemaining',
    'loadTicks',
    'budgetAtLoad',
    'expired',
    'expiryCount',
  };
  @override
  RunClockState initial() => const RunClockMachine().initial();
  @override
  RunClockEvent decodeEvent(qnt_mbt.RecordedAction action) {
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
      case 'loadFile':
        return const LoadFile();
      case 'finishFile':
        return const FinishFile();
      case 'progress':
        return const Progress();
      case 'tickLoading':
        return const TickLoading();
      case 'tickExecuting':
        return const TickExecuting();
      default:
        throw qnt_mbt.MbtProtocolException('Unknown action: ${action.name}');
    }
  }

  @override
  qnt_mbt.ReplayResult<RunClockState> apply(
    RunClockState previous,
    RunClockEvent event,
  ) {
    switch (const RunClockMachine().reduce(previous, event)) {
      case Applied(:final state):
        return qnt_mbt.ReplayApplied(state);
      case Rejected():
        return const qnt_mbt.ReplayRejected();
    }
  }

  @override
  Map<String, qnt_mbt.ItfValue> snapshot(RunClockState actual) => {
    'countLoading': qnt_mbt.ItfBool(actual.countLoading),
    'loading': qnt_mbt.ItfBool(actual.loading),
    'activeFiles': qnt_mbt.ItfInt(actual.activeFiles),
    'endedFiles': qnt_mbt.ItfInt(actual.endedFiles),
    'remaining': qnt_mbt.ItfInt(actual.remaining),
    'stallRemaining': qnt_mbt.ItfInt(actual.stallRemaining),
    'loadTicks': qnt_mbt.ItfInt(actual.loadTicks),
    'budgetAtLoad': qnt_mbt.ItfInt(actual.budgetAtLoad),
    'expired': qnt_mbt.ItfBool(actual.expired),
    'expiryCount': qnt_mbt.ItfInt(actual.expiryCount),
  };
}
