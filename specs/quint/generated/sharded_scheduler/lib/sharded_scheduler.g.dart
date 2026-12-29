// GENERATED CODE - DO NOT MODIFY BY HAND.
// mainFile: specs/quint/sharded_scheduler.qnt
// quintVersion: 0.35.1
// irVersion: 0.2
// generatorVersion: 0.1.0
// fingerprint: 41b8dbf94c35f599223a465eadb5a525eaff8203b0ae0cb7a1718e1b0cf2c287
// ignore_for_file: dead_code, no_leading_underscores_for_local_identifiers

BigInt _qntgenDiv(BigInt left, BigInt right) {
  if (right == BigInt.zero) {
    throw StateError('Quint division by zero');
  }
  return left ~/ right;
}

BigInt _qntgenMod(BigInt left, BigInt right) {
  if (right == BigInt.zero) {
    throw StateError('Quint modulus by zero');
  }
  return left.remainder(right);
}

BigInt bitAt(BigInt mask, BigInt index) => ((index == BigInt.zero)
    ? _qntgenMod(mask, BigInt.parse('2'))
    : _qntgenMod(_qntgenDiv(mask, BigInt.parse('2')), BigInt.parse('2')));

BigInt shardMaskBit(BigInt index) =>
    ((index == BigInt.zero) ? BigInt.one : BigInt.parse('2'));

BigInt countBits(BigInt mask) =>
    (bitAt(mask, BigInt.zero) + bitAt(mask, BigInt.one));

final class ShardedSchedulerState {
  const ShardedSchedulerState({
    required this.allShards,
    required this.phase1,
    required this.phase2,
    required this.nextShard1,
    required this.nextShard2,
    required this.started1,
    required this.started2,
    required this.inFlight1,
    required this.inFlight2,
    required this.seen1,
    required this.seen2,
    required this.verdict1,
    required this.verdict2,
    required this.settled1,
    required this.settled2,
    required this.settleCount1,
    required this.settleCount2,
    required this.deadline,
    required this.flightAtDeadline1,
    required this.flightAtDeadline2,
  });
  final bool allShards;
  final String phase1;
  final String phase2;
  final BigInt nextShard1;
  final BigInt nextShard2;
  final BigInt started1;
  final BigInt started2;
  final BigInt inFlight1;
  final BigInt inFlight2;
  final BigInt seen1;
  final BigInt seen2;
  final String verdict1;
  final String verdict2;
  final bool settled1;
  final bool settled2;
  final BigInt settleCount1;
  final BigInt settleCount2;
  final bool deadline;
  final BigInt flightAtDeadline1;
  final BigInt flightAtDeadline2;
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ShardedSchedulerState &&
          other.allShards == allShards &&
          other.phase1 == phase1 &&
          other.phase2 == phase2 &&
          other.nextShard1 == nextShard1 &&
          other.nextShard2 == nextShard2 &&
          other.started1 == started1 &&
          other.started2 == started2 &&
          other.inFlight1 == inFlight1 &&
          other.inFlight2 == inFlight2 &&
          other.seen1 == seen1 &&
          other.seen2 == seen2 &&
          other.verdict1 == verdict1 &&
          other.verdict2 == verdict2 &&
          other.settled1 == settled1 &&
          other.settled2 == settled2 &&
          other.settleCount1 == settleCount1 &&
          other.settleCount2 == settleCount2 &&
          other.deadline == deadline &&
          other.flightAtDeadline1 == flightAtDeadline1 &&
          other.flightAtDeadline2 == flightAtDeadline2;
  @override
  int get hashCode => Object.hashAll([
    allShards,
    phase1,
    phase2,
    nextShard1,
    nextShard2,
    started1,
    started2,
    inFlight1,
    inFlight2,
    seen1,
    seen2,
    verdict1,
    verdict2,
    settled1,
    settled2,
    settleCount1,
    settleCount2,
    deadline,
    flightAtDeadline1,
    flightAtDeadline2,
  ]);
  @override
  String toString() =>
      'ShardedSchedulerState(allShards: $allShards, phase1: $phase1, phase2: $phase2, nextShard1: $nextShard1, nextShard2: $nextShard2, started1: $started1, started2: $started2, inFlight1: $inFlight1, inFlight2: $inFlight2, seen1: $seen1, seen2: $seen2, verdict1: $verdict1, verdict2: $verdict2, settled1: $settled1, settled2: $settled2, settleCount1: $settleCount1, settleCount2: $settleCount2, deadline: $deadline, flightAtDeadline1: $flightAtDeadline1, flightAtDeadline2: $flightAtDeadline2)';
}

sealed class ShardedSchedulerEvent {
  const ShardedSchedulerEvent();
}

final class Configure extends ShardedSchedulerEvent {
  const Configure({required this.flag});
  final bool flag;
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is Configure && other.flag == flag;
  @override
  int get hashCode => Object.hashAll([flag]);
  @override
  String toString() => 'Configure(flag: $flag)';
}

final class BeginPrecheck extends ShardedSchedulerEvent {
  const BeginPrecheck();
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is BeginPrecheck;
  @override
  int get hashCode => Object.hashAll([]);
  @override
  String toString() => 'BeginPrecheck()';
}

final class FinishPrecheck extends ShardedSchedulerEvent {
  const FinishPrecheck({required this.skip});
  final bool skip;
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is FinishPrecheck && other.skip == skip;
  @override
  int get hashCode => Object.hashAll([skip]);
  @override
  String toString() => 'FinishPrecheck(skip: $skip)';
}

final class ReadyWithoutPrecheck extends ShardedSchedulerEvent {
  const ReadyWithoutPrecheck();
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is ReadyWithoutPrecheck;
  @override
  int get hashCode => Object.hashAll([]);
  @override
  String toString() => 'ReadyWithoutPrecheck()';
}

final class StartShard extends ShardedSchedulerEvent {
  const StartShard({required this.job, required this.shardIndex});
  final String job;
  final BigInt shardIndex;
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StartShard && other.job == job && other.shardIndex == shardIndex;
  @override
  int get hashCode => Object.hashAll([job, shardIndex]);
  @override
  String toString() => 'StartShard(job: $job, shardIndex: $shardIndex)';
}

final class CompleteShard extends ShardedSchedulerEvent {
  const CompleteShard({
    required this.job,
    required this.shardIndex,
    required this.outcome,
  });
  final String job;
  final BigInt shardIndex;
  final String outcome;
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CompleteShard &&
          other.job == job &&
          other.shardIndex == shardIndex &&
          other.outcome == outcome;
  @override
  int get hashCode => Object.hashAll([job, shardIndex, outcome]);
  @override
  String toString() =>
      'CompleteShard(job: $job, shardIndex: $shardIndex, outcome: $outcome)';
}

final class StopAtDeadline extends ShardedSchedulerEvent {
  const StopAtDeadline();
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is StopAtDeadline;
  @override
  int get hashCode => Object.hashAll([]);
  @override
  String toString() => 'StopAtDeadline()';
}

sealed class ShardedSchedulerTransition {
  const ShardedSchedulerTransition();
}

final class Applied extends ShardedSchedulerTransition {
  const Applied(this.state);
  final ShardedSchedulerState state;
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is Applied && other.state == state;
  @override
  int get hashCode => Object.hashAll([state]);
  @override
  String toString() => 'Applied(state: $state)';
}

final class Rejected extends ShardedSchedulerTransition {
  const Rejected();
  @override
  bool operator ==(Object other) => identical(this, other) || other is Rejected;
  @override
  int get hashCode => Object.hashAll([]);
  @override
  String toString() => 'Rejected()';
}

final class ShardedSchedulerMachine {
  const ShardedSchedulerMachine();
  ShardedSchedulerState initial() => ShardedSchedulerState(
    allShards: true,
    phase1: "pending",
    phase2: "pending",
    nextShard1: BigInt.zero,
    nextShard2: BigInt.zero,
    started1: BigInt.zero,
    started2: BigInt.zero,
    inFlight1: BigInt.zero,
    inFlight2: BigInt.zero,
    seen1: BigInt.zero,
    seen2: BigInt.zero,
    verdict1: "None",
    verdict2: "None",
    settled1: false,
    settled2: false,
    settleCount1: BigInt.zero,
    settleCount2: BigInt.zero,
    deadline: false,
    flightAtDeadline1: BigInt.zero,
    flightAtDeadline2: BigInt.zero,
  );
  ShardedSchedulerTransition reduce(
    ShardedSchedulerState state,
    ShardedSchedulerEvent event,
  ) {
    switch (event) {
      case Configure(flag: final _p0):
        if (!((((((((((((((((((state.phase1 == "pending") &&
                                                                        (state.phase2 ==
                                                                            "pending")) &&
                                                                    (state.nextShard1 ==
                                                                        BigInt
                                                                            .zero)) &&
                                                                (state.nextShard2 ==
                                                                    BigInt
                                                                        .zero)) &&
                                                            (state.started1 ==
                                                                BigInt.zero)) &&
                                                        (state.started2 ==
                                                            BigInt.zero)) &&
                                                    (state.inFlight1 ==
                                                        BigInt.zero)) &&
                                                (state.inFlight2 ==
                                                    BigInt.zero)) &&
                                            (state.seen1 == BigInt.zero)) &&
                                        (state.seen2 == BigInt.zero)) &&
                                    (state.verdict1 == "None")) &&
                                (state.verdict2 == "None")) &&
                            !(state.settled1)) &&
                        !(state.settled2)) &&
                    (state.settleCount1 == BigInt.zero)) &&
                (state.settleCount2 == BigInt.zero)) &&
            !(state.deadline)))) {
          return const Rejected();
        }
        return Applied(
          ShardedSchedulerState(
            allShards: _p0,
            phase1: state.phase1,
            phase2: state.phase2,
            nextShard1: state.nextShard1,
            nextShard2: state.nextShard2,
            started1: state.started1,
            started2: state.started2,
            inFlight1: state.inFlight1,
            inFlight2: state.inFlight2,
            seen1: state.seen1,
            seen2: state.seen2,
            verdict1: state.verdict1,
            verdict2: state.verdict2,
            settled1: state.settled1,
            settled2: state.settled2,
            settleCount1: state.settleCount1,
            settleCount2: state.settleCount2,
            deadline: state.deadline,
            flightAtDeadline1: state.flightAtDeadline1,
            flightAtDeadline2: state.flightAtDeadline2,
          ),
        );
      case BeginPrecheck():
        if (!((state.phase1 == "pending"))) {
          return const Rejected();
        }
        return Applied(
          ShardedSchedulerState(
            allShards: state.allShards,
            phase1: "checking",
            phase2: state.phase2,
            nextShard1: state.nextShard1,
            nextShard2: state.nextShard2,
            started1: state.started1,
            started2: state.started2,
            inFlight1: state.inFlight1,
            inFlight2: state.inFlight2,
            seen1: state.seen1,
            seen2: state.seen2,
            verdict1: state.verdict1,
            verdict2: state.verdict2,
            settled1: state.settled1,
            settled2: state.settled2,
            settleCount1: state.settleCount1,
            settleCount2: state.settleCount2,
            deadline: state.deadline,
            flightAtDeadline1: state.flightAtDeadline1,
            flightAtDeadline2: state.flightAtDeadline2,
          ),
        );
      case FinishPrecheck(skip: final _p0):
        if (!((state.phase1 == "checking"))) {
          return const Rejected();
        }
        return Applied(
          ShardedSchedulerState(
            allShards: state.allShards,
            phase1: (_p0 ? "settled" : "ready"),
            phase2: state.phase2,
            nextShard1: state.nextShard1,
            nextShard2: state.nextShard2,
            started1: state.started1,
            started2: state.started2,
            inFlight1: state.inFlight1,
            inFlight2: state.inFlight2,
            seen1: state.seen1,
            seen2: state.seen2,
            verdict1: (_p0 ? "Precheck" : state.verdict1),
            verdict2: state.verdict2,
            settled1: (_p0 ? true : state.settled1),
            settled2: state.settled2,
            settleCount1: (_p0
                ? (state.settleCount1 + BigInt.one)
                : state.settleCount1),
            settleCount2: state.settleCount2,
            deadline: state.deadline,
            flightAtDeadline1: state.flightAtDeadline1,
            flightAtDeadline2: state.flightAtDeadline2,
          ),
        );
      case ReadyWithoutPrecheck():
        if (!((state.phase2 == "pending"))) {
          return const Rejected();
        }
        return Applied(
          ShardedSchedulerState(
            allShards: state.allShards,
            phase1: state.phase1,
            phase2: "ready",
            nextShard1: state.nextShard1,
            nextShard2: state.nextShard2,
            started1: state.started1,
            started2: state.started2,
            inFlight1: state.inFlight1,
            inFlight2: state.inFlight2,
            seen1: state.seen1,
            seen2: state.seen2,
            verdict1: state.verdict1,
            verdict2: state.verdict2,
            settled1: state.settled1,
            settled2: state.settled2,
            settleCount1: state.settleCount1,
            settleCount2: state.settleCount2,
            deadline: state.deadline,
            flightAtDeadline1: state.flightAtDeadline1,
            flightAtDeadline2: state.flightAtDeadline2,
          ),
        );
      case StartShard(job: final _p0, shardIndex: final _p1):
        if (!((() {
          final _l0 = ((_p0 == "j1")
              ? ((((((((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            (countBits(state.started1) ==
                                                state.nextShard1)) &&
                                        (_p1 == state.nextShard1)) &&
                                    (countBits(state.inFlight1) ==
                                        BigInt.zero)) &&
                                ((state.phase1 != "checking") ||
                                    ((countBits(state.inFlight1) +
                                            countBits(state.inFlight2)) <
                                        BigInt.one))) &&
                            (bitAt(state.started1, _p1) == BigInt.zero)) &&
                        ((countBits(state.inFlight1) +
                                countBits(state.inFlight2)) <
                            BigInt.parse('2'))) &&
                    !(state.deadline))
              : (((((((((((state.phase2 == "ready") ||
                                                        (state.phase2 ==
                                                            "running")) &&
                                                    (state.nextShard2 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started2) ==
                                                    state.nextShard2)) &&
                                            (_p1 == state.nextShard2)) &&
                                        (countBits(state.inFlight2) ==
                                            BigInt.zero)) &&
                                    !(((((state.phase1 == "ready") ||
                                                (state.phase1 == "running")) &&
                                            (state.nextShard1 <
                                                BigInt.parse('2'))) &&
                                        !(state.settled1)))) &&
                                ((state.phase1 != "checking") ||
                                    ((countBits(state.inFlight1) +
                                            countBits(state.inFlight2)) <
                                        BigInt.one))) &&
                            (bitAt(state.started2, _p1) == BigInt.zero)) &&
                        ((countBits(state.inFlight1) +
                                countBits(state.inFlight2)) <
                            BigInt.parse('2'))) &&
                    !(state.deadline)));
          return _l0;
        })())) {
          return const Rejected();
        }
        return Applied(
          ShardedSchedulerState(
            allShards: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return state.allShards;
            })(),
            phase1: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return ((_p0 == "j1") ? "running" : state.phase1);
            })(),
            phase2: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return ((_p0 == "j2") ? "running" : state.phase2);
            })(),
            nextShard1: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return ((_p0 == "j1")
                  ? (state.nextShard1 + BigInt.one)
                  : state.nextShard1);
            })(),
            nextShard2: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return ((_p0 == "j2")
                  ? (state.nextShard2 + BigInt.one)
                  : state.nextShard2);
            })(),
            started1: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return ((_p0 == "j1")
                  ? (state.started1 + shardMaskBit(_p1))
                  : state.started1);
            })(),
            started2: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return ((_p0 == "j2")
                  ? (state.started2 + shardMaskBit(_p1))
                  : state.started2);
            })(),
            inFlight1: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return ((_p0 == "j1")
                  ? (state.inFlight1 + shardMaskBit(_p1))
                  : state.inFlight1);
            })(),
            inFlight2: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return ((_p0 == "j2")
                  ? (state.inFlight2 + shardMaskBit(_p1))
                  : state.inFlight2);
            })(),
            seen1: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return state.seen1;
            })(),
            seen2: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return state.seen2;
            })(),
            verdict1: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return state.verdict1;
            })(),
            verdict2: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return state.verdict2;
            })(),
            settled1: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return state.settled1;
            })(),
            settled2: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return state.settled2;
            })(),
            settleCount1: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return state.settleCount1;
            })(),
            settleCount2: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return state.settleCount2;
            })(),
            deadline: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return state.deadline;
            })(),
            flightAtDeadline1: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return state.flightAtDeadline1;
            })(),
            flightAtDeadline2: (() {
              final _ = ((_p0 == "j1")
                  ? ((((((((((state.phase1 == "ready") ||
                                                        (state.phase1 ==
                                                            "running")) &&
                                                    (state.nextShard1 <
                                                        BigInt.parse('2'))) &&
                                                (countBits(state.started1) ==
                                                    state.nextShard1)) &&
                                            (_p1 == state.nextShard1)) &&
                                        (countBits(state.inFlight1) ==
                                            BigInt.zero)) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started1, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline))
                  : (((((((((((state.phase2 == "ready") ||
                                                            (state.phase2 ==
                                                                "running")) &&
                                                        (state.nextShard2 <
                                                            BigInt.parse(
                                                              '2',
                                                            ))) &&
                                                    (countBits(
                                                          state.started2,
                                                        ) ==
                                                        state.nextShard2)) &&
                                                (_p1 == state.nextShard2)) &&
                                            (countBits(state.inFlight2) ==
                                                BigInt.zero)) &&
                                        !(((((state.phase1 == "ready") ||
                                                    (state.phase1 ==
                                                        "running")) &&
                                                (state.nextShard1 <
                                                    BigInt.parse('2'))) &&
                                            !(state.settled1)))) &&
                                    ((state.phase1 != "checking") ||
                                        ((countBits(state.inFlight1) +
                                                countBits(state.inFlight2)) <
                                            BigInt.one))) &&
                                (bitAt(state.started2, _p1) == BigInt.zero)) &&
                            ((countBits(state.inFlight1) +
                                    countBits(state.inFlight2)) <
                                BigInt.parse('2'))) &&
                        !(state.deadline)));
              return state.flightAtDeadline2;
            })(),
          ),
        );
      case CompleteShard(
        job: final _p0,
        shardIndex: final _p1,
        outcome: final _p2,
      ):
        if (!((() {
          final _l0 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
          return (() {
            final _l1 = (bitAt(_l0, _p1) == BigInt.one);
            return (() {
              final _l2 = ((_p0 == "j1")
                  ? ((state.phase1 == "settled")
                        ? state.seen1
                        : ((bitAt(state.seen1, _p1) == BigInt.one)
                              ? state.seen1
                              : (state.seen1 + shardMaskBit(_p1))))
                  : state.seen1);
              return (() {
                final _l3 = ((_p0 == "j2")
                    ? ((state.phase2 == "settled")
                          ? state.seen2
                          : ((bitAt(state.seen2, _p1) == BigInt.one)
                                ? state.seen2
                                : (state.seen2 + shardMaskBit(_p1))))
                    : state.seen2);
                return (() {
                  final _l4 = ((_p0 == "j1")
                      ? (state.inFlight1 - shardMaskBit(_p1))
                      : state.inFlight1);
                  return (() {
                    final _l5 = ((_p0 == "j2")
                        ? (state.inFlight2 - shardMaskBit(_p1))
                        : state.inFlight2);
                    return (() {
                      final _l6 = (countBits(_l2) == BigInt.parse('2'));
                      return (() {
                        final _l7 = (countBits(_l3) == BigInt.parse('2'));
                        return (() {
                          final _l8 = (state.allShards
                              ? (_p2 == "Timeout")
                              : (_p2 != "Survived"));
                          return (() {
                            final _l9 = ((state.phase1 == "settled")
                                ? false
                                : (_l8 || (_l6 && (_l4 == BigInt.zero))));
                            return (() {
                              final _l10 = ((state.phase2 == "settled")
                                  ? false
                                  : (_l8 || (_l7 && (_l5 == BigInt.zero))));
                              return (() {
                                final _l11 =
                                    (((state.verdict1 == "Killed") ||
                                        (_p2 == "Killed"))
                                    ? "Killed"
                                    : (((state.verdict1 == "RuntimeError") ||
                                              (_p2 == "RuntimeError"))
                                          ? "RuntimeError"
                                          : "Survived"));
                                return (() {
                                  final _l12 =
                                      (((state.verdict2 == "Killed") ||
                                          (_p2 == "Killed"))
                                      ? "Killed"
                                      : (((state.verdict2 == "RuntimeError") ||
                                                (_p2 == "RuntimeError"))
                                            ? "RuntimeError"
                                            : "Survived"));
                                  return (() {
                                    final _l13 = (_l8
                                        ? _p2
                                        : (state.allShards
                                              ? _l11
                                              : "Survived"));
                                    return (() {
                                      final _l14 = (_l8
                                          ? _p2
                                          : (state.allShards
                                                ? _l12
                                                : "Survived"));
                                      return (() {
                                        final _ = ((_p0 != "j1")
                                            ? state.verdict1
                                            : ((state.phase1 == "settled")
                                                  ? state.verdict1
                                                  : (_l9 ? _l13 : _l11)));
                                        return (() {
                                          final _ = ((_p0 != "j2")
                                              ? state.verdict2
                                              : ((state.phase2 == "settled")
                                                    ? state.verdict2
                                                    : (_l10 ? _l14 : _l12)));
                                          return (() {
                                            final _ = ((_p0 == "j1") && _l9);
                                            return (() {
                                              final _ = ((_p0 == "j2") && _l10);
                                              return _l1;
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })();
          })();
        })())) {
          return const Rejected();
        }
        return Applied(
          ShardedSchedulerState(
            allShards: (() {
              final _l15 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l15, _p1) == BigInt.one);
                return (() {
                  final _l16 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l17 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l18 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l19 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l20 = (countBits(_l16) == BigInt.parse('2'));
                          return (() {
                            final _l21 = (countBits(_l17) == BigInt.parse('2'));
                            return (() {
                              final _l22 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l23 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l22 ||
                                          (_l20 && (_l18 == BigInt.zero))));
                                return (() {
                                  final _l24 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l22 ||
                                            (_l21 && (_l19 == BigInt.zero))));
                                  return (() {
                                    final _l25 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l26 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l27 = (_l22
                                            ? _p2
                                            : (state.allShards
                                                  ? _l25
                                                  : "Survived"));
                                        return (() {
                                          final _l28 = (_l22
                                              ? _p2
                                              : (state.allShards
                                                    ? _l26
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l23 ? _l27 : _l25)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l24
                                                              ? _l28
                                                              : _l26)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l23);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l24);
                                                  return state.allShards;
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            phase1: (() {
              final _l29 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l29, _p1) == BigInt.one);
                return (() {
                  final _l30 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l31 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l32 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l33 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l34 = (countBits(_l30) == BigInt.parse('2'));
                          return (() {
                            final _l35 = (countBits(_l31) == BigInt.parse('2'));
                            return (() {
                              final _l36 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l37 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l36 ||
                                          (_l34 && (_l32 == BigInt.zero))));
                                return (() {
                                  final _l38 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l36 ||
                                            (_l35 && (_l33 == BigInt.zero))));
                                  return (() {
                                    final _l39 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l40 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l41 = (_l36
                                            ? _p2
                                            : (state.allShards
                                                  ? _l39
                                                  : "Survived"));
                                        return (() {
                                          final _l42 = (_l36
                                              ? _p2
                                              : (state.allShards
                                                    ? _l40
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l37 ? _l41 : _l39)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l38
                                                              ? _l42
                                                              : _l40)));
                                              return (() {
                                                final _l43 =
                                                    ((_p0 == "j1") && _l37);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l38);
                                                  return (_l43
                                                      ? "settled"
                                                      : state.phase1);
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            phase2: (() {
              final _l44 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l44, _p1) == BigInt.one);
                return (() {
                  final _l45 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l46 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l47 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l48 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l49 = (countBits(_l45) == BigInt.parse('2'));
                          return (() {
                            final _l50 = (countBits(_l46) == BigInt.parse('2'));
                            return (() {
                              final _l51 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l52 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l51 ||
                                          (_l49 && (_l47 == BigInt.zero))));
                                return (() {
                                  final _l53 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l51 ||
                                            (_l50 && (_l48 == BigInt.zero))));
                                  return (() {
                                    final _l54 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l55 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l56 = (_l51
                                            ? _p2
                                            : (state.allShards
                                                  ? _l54
                                                  : "Survived"));
                                        return (() {
                                          final _l57 = (_l51
                                              ? _p2
                                              : (state.allShards
                                                    ? _l55
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l52 ? _l56 : _l54)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l53
                                                              ? _l57
                                                              : _l55)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l52);
                                                return (() {
                                                  final _l58 =
                                                      ((_p0 == "j2") && _l53);
                                                  return (_l58
                                                      ? "settled"
                                                      : state.phase2);
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            nextShard1: (() {
              final _l59 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l59, _p1) == BigInt.one);
                return (() {
                  final _l60 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l61 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l62 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l63 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l64 = (countBits(_l60) == BigInt.parse('2'));
                          return (() {
                            final _l65 = (countBits(_l61) == BigInt.parse('2'));
                            return (() {
                              final _l66 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l67 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l66 ||
                                          (_l64 && (_l62 == BigInt.zero))));
                                return (() {
                                  final _l68 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l66 ||
                                            (_l65 && (_l63 == BigInt.zero))));
                                  return (() {
                                    final _l69 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l70 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l71 = (_l66
                                            ? _p2
                                            : (state.allShards
                                                  ? _l69
                                                  : "Survived"));
                                        return (() {
                                          final _l72 = (_l66
                                              ? _p2
                                              : (state.allShards
                                                    ? _l70
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l67 ? _l71 : _l69)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l68
                                                              ? _l72
                                                              : _l70)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l67);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l68);
                                                  return state.nextShard1;
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            nextShard2: (() {
              final _l73 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l73, _p1) == BigInt.one);
                return (() {
                  final _l74 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l75 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l76 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l77 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l78 = (countBits(_l74) == BigInt.parse('2'));
                          return (() {
                            final _l79 = (countBits(_l75) == BigInt.parse('2'));
                            return (() {
                              final _l80 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l81 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l80 ||
                                          (_l78 && (_l76 == BigInt.zero))));
                                return (() {
                                  final _l82 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l80 ||
                                            (_l79 && (_l77 == BigInt.zero))));
                                  return (() {
                                    final _l83 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l84 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l85 = (_l80
                                            ? _p2
                                            : (state.allShards
                                                  ? _l83
                                                  : "Survived"));
                                        return (() {
                                          final _l86 = (_l80
                                              ? _p2
                                              : (state.allShards
                                                    ? _l84
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l81 ? _l85 : _l83)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l82
                                                              ? _l86
                                                              : _l84)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l81);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l82);
                                                  return state.nextShard2;
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            started1: (() {
              final _l87 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l87, _p1) == BigInt.one);
                return (() {
                  final _l88 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l89 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l90 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l91 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l92 = (countBits(_l88) == BigInt.parse('2'));
                          return (() {
                            final _l93 = (countBits(_l89) == BigInt.parse('2'));
                            return (() {
                              final _l94 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l95 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l94 ||
                                          (_l92 && (_l90 == BigInt.zero))));
                                return (() {
                                  final _l96 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l94 ||
                                            (_l93 && (_l91 == BigInt.zero))));
                                  return (() {
                                    final _l97 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l98 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l99 = (_l94
                                            ? _p2
                                            : (state.allShards
                                                  ? _l97
                                                  : "Survived"));
                                        return (() {
                                          final _l100 = (_l94
                                              ? _p2
                                              : (state.allShards
                                                    ? _l98
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l95 ? _l99 : _l97)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l96
                                                              ? _l100
                                                              : _l98)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l95);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l96);
                                                  return state.started1;
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            started2: (() {
              final _l101 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l101, _p1) == BigInt.one);
                return (() {
                  final _l102 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l103 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l104 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l105 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l106 = (countBits(_l102) == BigInt.parse('2'));
                          return (() {
                            final _l107 =
                                (countBits(_l103) == BigInt.parse('2'));
                            return (() {
                              final _l108 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l109 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l108 ||
                                          (_l106 && (_l104 == BigInt.zero))));
                                return (() {
                                  final _l110 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l108 ||
                                            (_l107 && (_l105 == BigInt.zero))));
                                  return (() {
                                    final _l111 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l112 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l113 = (_l108
                                            ? _p2
                                            : (state.allShards
                                                  ? _l111
                                                  : "Survived"));
                                        return (() {
                                          final _l114 = (_l108
                                              ? _p2
                                              : (state.allShards
                                                    ? _l112
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l109
                                                            ? _l113
                                                            : _l111)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l110
                                                              ? _l114
                                                              : _l112)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l109);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l110);
                                                  return state.started2;
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            inFlight1: (() {
              final _l115 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l115, _p1) == BigInt.one);
                return (() {
                  final _l116 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l117 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l118 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l119 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l120 = (countBits(_l116) == BigInt.parse('2'));
                          return (() {
                            final _l121 =
                                (countBits(_l117) == BigInt.parse('2'));
                            return (() {
                              final _l122 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l123 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l122 ||
                                          (_l120 && (_l118 == BigInt.zero))));
                                return (() {
                                  final _l124 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l122 ||
                                            (_l121 && (_l119 == BigInt.zero))));
                                  return (() {
                                    final _l125 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l126 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l127 = (_l122
                                            ? _p2
                                            : (state.allShards
                                                  ? _l125
                                                  : "Survived"));
                                        return (() {
                                          final _l128 = (_l122
                                              ? _p2
                                              : (state.allShards
                                                    ? _l126
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l123
                                                            ? _l127
                                                            : _l125)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l124
                                                              ? _l128
                                                              : _l126)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l123);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l124);
                                                  return ((_p0 == "j1")
                                                      ? (state.inFlight1 -
                                                            shardMaskBit(_p1))
                                                      : state.inFlight1);
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            inFlight2: (() {
              final _l129 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l129, _p1) == BigInt.one);
                return (() {
                  final _l130 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l131 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l132 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l133 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l134 = (countBits(_l130) == BigInt.parse('2'));
                          return (() {
                            final _l135 =
                                (countBits(_l131) == BigInt.parse('2'));
                            return (() {
                              final _l136 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l137 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l136 ||
                                          (_l134 && (_l132 == BigInt.zero))));
                                return (() {
                                  final _l138 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l136 ||
                                            (_l135 && (_l133 == BigInt.zero))));
                                  return (() {
                                    final _l139 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l140 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l141 = (_l136
                                            ? _p2
                                            : (state.allShards
                                                  ? _l139
                                                  : "Survived"));
                                        return (() {
                                          final _l142 = (_l136
                                              ? _p2
                                              : (state.allShards
                                                    ? _l140
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l137
                                                            ? _l141
                                                            : _l139)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l138
                                                              ? _l142
                                                              : _l140)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l137);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l138);
                                                  return ((_p0 == "j2")
                                                      ? (state.inFlight2 -
                                                            shardMaskBit(_p1))
                                                      : state.inFlight2);
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            seen1: (() {
              final _l143 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l143, _p1) == BigInt.one);
                return (() {
                  final _l144 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l145 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l146 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l147 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l148 = (countBits(_l144) == BigInt.parse('2'));
                          return (() {
                            final _l149 =
                                (countBits(_l145) == BigInt.parse('2'));
                            return (() {
                              final _l150 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l151 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l150 ||
                                          (_l148 && (_l146 == BigInt.zero))));
                                return (() {
                                  final _l152 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l150 ||
                                            (_l149 && (_l147 == BigInt.zero))));
                                  return (() {
                                    final _l153 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l154 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l155 = (_l150
                                            ? _p2
                                            : (state.allShards
                                                  ? _l153
                                                  : "Survived"));
                                        return (() {
                                          final _l156 = (_l150
                                              ? _p2
                                              : (state.allShards
                                                    ? _l154
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l151
                                                            ? _l155
                                                            : _l153)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l152
                                                              ? _l156
                                                              : _l154)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l151);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l152);
                                                  return _l144;
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            seen2: (() {
              final _l157 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l157, _p1) == BigInt.one);
                return (() {
                  final _l158 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l159 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l160 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l161 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l162 = (countBits(_l158) == BigInt.parse('2'));
                          return (() {
                            final _l163 =
                                (countBits(_l159) == BigInt.parse('2'));
                            return (() {
                              final _l164 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l165 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l164 ||
                                          (_l162 && (_l160 == BigInt.zero))));
                                return (() {
                                  final _l166 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l164 ||
                                            (_l163 && (_l161 == BigInt.zero))));
                                  return (() {
                                    final _l167 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l168 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l169 = (_l164
                                            ? _p2
                                            : (state.allShards
                                                  ? _l167
                                                  : "Survived"));
                                        return (() {
                                          final _l170 = (_l164
                                              ? _p2
                                              : (state.allShards
                                                    ? _l168
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l165
                                                            ? _l169
                                                            : _l167)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l166
                                                              ? _l170
                                                              : _l168)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l165);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l166);
                                                  return _l159;
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            verdict1: (() {
              final _l171 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l171, _p1) == BigInt.one);
                return (() {
                  final _l172 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l173 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l174 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l175 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l176 = (countBits(_l172) == BigInt.parse('2'));
                          return (() {
                            final _l177 =
                                (countBits(_l173) == BigInt.parse('2'));
                            return (() {
                              final _l178 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l179 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l178 ||
                                          (_l176 && (_l174 == BigInt.zero))));
                                return (() {
                                  final _l180 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l178 ||
                                            (_l177 && (_l175 == BigInt.zero))));
                                  return (() {
                                    final _l181 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l182 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l183 = (_l178
                                            ? _p2
                                            : (state.allShards
                                                  ? _l181
                                                  : "Survived"));
                                        return (() {
                                          final _l184 = (_l178
                                              ? _p2
                                              : (state.allShards
                                                    ? _l182
                                                    : "Survived"));
                                          return (() {
                                            final _l185 = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l179
                                                            ? _l183
                                                            : _l181)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l180
                                                              ? _l184
                                                              : _l182)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l179);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l180);
                                                  return _l185;
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            verdict2: (() {
              final _l186 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l186, _p1) == BigInt.one);
                return (() {
                  final _l187 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l188 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l189 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l190 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l191 = (countBits(_l187) == BigInt.parse('2'));
                          return (() {
                            final _l192 =
                                (countBits(_l188) == BigInt.parse('2'));
                            return (() {
                              final _l193 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l194 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l193 ||
                                          (_l191 && (_l189 == BigInt.zero))));
                                return (() {
                                  final _l195 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l193 ||
                                            (_l192 && (_l190 == BigInt.zero))));
                                  return (() {
                                    final _l196 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l197 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l198 = (_l193
                                            ? _p2
                                            : (state.allShards
                                                  ? _l196
                                                  : "Survived"));
                                        return (() {
                                          final _l199 = (_l193
                                              ? _p2
                                              : (state.allShards
                                                    ? _l197
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l194
                                                            ? _l198
                                                            : _l196)));
                                            return (() {
                                              final _l200 = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l195
                                                              ? _l199
                                                              : _l197)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l194);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l195);
                                                  return _l200;
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            settled1: (() {
              final _l201 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l201, _p1) == BigInt.one);
                return (() {
                  final _l202 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l203 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l204 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l205 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l206 = (countBits(_l202) == BigInt.parse('2'));
                          return (() {
                            final _l207 =
                                (countBits(_l203) == BigInt.parse('2'));
                            return (() {
                              final _l208 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l209 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l208 ||
                                          (_l206 && (_l204 == BigInt.zero))));
                                return (() {
                                  final _l210 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l208 ||
                                            (_l207 && (_l205 == BigInt.zero))));
                                  return (() {
                                    final _l211 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l212 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l213 = (_l208
                                            ? _p2
                                            : (state.allShards
                                                  ? _l211
                                                  : "Survived"));
                                        return (() {
                                          final _l214 = (_l208
                                              ? _p2
                                              : (state.allShards
                                                    ? _l212
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l209
                                                            ? _l213
                                                            : _l211)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l210
                                                              ? _l214
                                                              : _l212)));
                                              return (() {
                                                final _l215 =
                                                    ((_p0 == "j1") && _l209);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l210);
                                                  return (_l215
                                                      ? true
                                                      : state.settled1);
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            settled2: (() {
              final _l216 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l216, _p1) == BigInt.one);
                return (() {
                  final _l217 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l218 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l219 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l220 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l221 = (countBits(_l217) == BigInt.parse('2'));
                          return (() {
                            final _l222 =
                                (countBits(_l218) == BigInt.parse('2'));
                            return (() {
                              final _l223 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l224 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l223 ||
                                          (_l221 && (_l219 == BigInt.zero))));
                                return (() {
                                  final _l225 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l223 ||
                                            (_l222 && (_l220 == BigInt.zero))));
                                  return (() {
                                    final _l226 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l227 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l228 = (_l223
                                            ? _p2
                                            : (state.allShards
                                                  ? _l226
                                                  : "Survived"));
                                        return (() {
                                          final _l229 = (_l223
                                              ? _p2
                                              : (state.allShards
                                                    ? _l227
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l224
                                                            ? _l228
                                                            : _l226)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l225
                                                              ? _l229
                                                              : _l227)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l224);
                                                return (() {
                                                  final _l230 =
                                                      ((_p0 == "j2") && _l225);
                                                  return (_l230
                                                      ? true
                                                      : state.settled2);
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            settleCount1: (() {
              final _l231 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l231, _p1) == BigInt.one);
                return (() {
                  final _l232 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l233 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l234 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l235 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l236 = (countBits(_l232) == BigInt.parse('2'));
                          return (() {
                            final _l237 =
                                (countBits(_l233) == BigInt.parse('2'));
                            return (() {
                              final _l238 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l239 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l238 ||
                                          (_l236 && (_l234 == BigInt.zero))));
                                return (() {
                                  final _l240 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l238 ||
                                            (_l237 && (_l235 == BigInt.zero))));
                                  return (() {
                                    final _l241 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l242 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l243 = (_l238
                                            ? _p2
                                            : (state.allShards
                                                  ? _l241
                                                  : "Survived"));
                                        return (() {
                                          final _l244 = (_l238
                                              ? _p2
                                              : (state.allShards
                                                    ? _l242
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l239
                                                            ? _l243
                                                            : _l241)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l240
                                                              ? _l244
                                                              : _l242)));
                                              return (() {
                                                final _l245 =
                                                    ((_p0 == "j1") && _l239);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l240);
                                                  return (_l245
                                                      ? (state.settleCount1 +
                                                            BigInt.one)
                                                      : state.settleCount1);
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            settleCount2: (() {
              final _l246 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l246, _p1) == BigInt.one);
                return (() {
                  final _l247 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l248 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l249 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l250 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l251 = (countBits(_l247) == BigInt.parse('2'));
                          return (() {
                            final _l252 =
                                (countBits(_l248) == BigInt.parse('2'));
                            return (() {
                              final _l253 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l254 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l253 ||
                                          (_l251 && (_l249 == BigInt.zero))));
                                return (() {
                                  final _l255 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l253 ||
                                            (_l252 && (_l250 == BigInt.zero))));
                                  return (() {
                                    final _l256 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l257 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l258 = (_l253
                                            ? _p2
                                            : (state.allShards
                                                  ? _l256
                                                  : "Survived"));
                                        return (() {
                                          final _l259 = (_l253
                                              ? _p2
                                              : (state.allShards
                                                    ? _l257
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l254
                                                            ? _l258
                                                            : _l256)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l255
                                                              ? _l259
                                                              : _l257)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l254);
                                                return (() {
                                                  final _l260 =
                                                      ((_p0 == "j2") && _l255);
                                                  return (_l260
                                                      ? (state.settleCount2 +
                                                            BigInt.one)
                                                      : state.settleCount2);
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            deadline: (() {
              final _l261 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l261, _p1) == BigInt.one);
                return (() {
                  final _l262 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l263 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l264 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l265 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l266 = (countBits(_l262) == BigInt.parse('2'));
                          return (() {
                            final _l267 =
                                (countBits(_l263) == BigInt.parse('2'));
                            return (() {
                              final _l268 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l269 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l268 ||
                                          (_l266 && (_l264 == BigInt.zero))));
                                return (() {
                                  final _l270 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l268 ||
                                            (_l267 && (_l265 == BigInt.zero))));
                                  return (() {
                                    final _l271 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l272 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l273 = (_l268
                                            ? _p2
                                            : (state.allShards
                                                  ? _l271
                                                  : "Survived"));
                                        return (() {
                                          final _l274 = (_l268
                                              ? _p2
                                              : (state.allShards
                                                    ? _l272
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l269
                                                            ? _l273
                                                            : _l271)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l270
                                                              ? _l274
                                                              : _l272)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l269);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l270);
                                                  return state.deadline;
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            flightAtDeadline1: (() {
              final _l275 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l275, _p1) == BigInt.one);
                return (() {
                  final _l276 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l277 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l278 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l279 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l280 = (countBits(_l276) == BigInt.parse('2'));
                          return (() {
                            final _l281 =
                                (countBits(_l277) == BigInt.parse('2'));
                            return (() {
                              final _l282 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l283 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l282 ||
                                          (_l280 && (_l278 == BigInt.zero))));
                                return (() {
                                  final _l284 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l282 ||
                                            (_l281 && (_l279 == BigInt.zero))));
                                  return (() {
                                    final _l285 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l286 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l287 = (_l282
                                            ? _p2
                                            : (state.allShards
                                                  ? _l285
                                                  : "Survived"));
                                        return (() {
                                          final _l288 = (_l282
                                              ? _p2
                                              : (state.allShards
                                                    ? _l286
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l283
                                                            ? _l287
                                                            : _l285)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l284
                                                              ? _l288
                                                              : _l286)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l283);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l284);
                                                  return state
                                                      .flightAtDeadline1;
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
            flightAtDeadline2: (() {
              final _l289 = ((_p0 == "j1") ? state.inFlight1 : state.inFlight2);
              return (() {
                final _ = (bitAt(_l289, _p1) == BigInt.one);
                return (() {
                  final _l290 = ((_p0 == "j1")
                      ? ((state.phase1 == "settled")
                            ? state.seen1
                            : ((bitAt(state.seen1, _p1) == BigInt.one)
                                  ? state.seen1
                                  : (state.seen1 + shardMaskBit(_p1))))
                      : state.seen1);
                  return (() {
                    final _l291 = ((_p0 == "j2")
                        ? ((state.phase2 == "settled")
                              ? state.seen2
                              : ((bitAt(state.seen2, _p1) == BigInt.one)
                                    ? state.seen2
                                    : (state.seen2 + shardMaskBit(_p1))))
                        : state.seen2);
                    return (() {
                      final _l292 = ((_p0 == "j1")
                          ? (state.inFlight1 - shardMaskBit(_p1))
                          : state.inFlight1);
                      return (() {
                        final _l293 = ((_p0 == "j2")
                            ? (state.inFlight2 - shardMaskBit(_p1))
                            : state.inFlight2);
                        return (() {
                          final _l294 = (countBits(_l290) == BigInt.parse('2'));
                          return (() {
                            final _l295 =
                                (countBits(_l291) == BigInt.parse('2'));
                            return (() {
                              final _l296 = (state.allShards
                                  ? (_p2 == "Timeout")
                                  : (_p2 != "Survived"));
                              return (() {
                                final _l297 = ((state.phase1 == "settled")
                                    ? false
                                    : (_l296 ||
                                          (_l294 && (_l292 == BigInt.zero))));
                                return (() {
                                  final _l298 = ((state.phase2 == "settled")
                                      ? false
                                      : (_l296 ||
                                            (_l295 && (_l293 == BigInt.zero))));
                                  return (() {
                                    final _l299 =
                                        (((state.verdict1 == "Killed") ||
                                            (_p2 == "Killed"))
                                        ? "Killed"
                                        : (((state.verdict1 ==
                                                      "RuntimeError") ||
                                                  (_p2 == "RuntimeError"))
                                              ? "RuntimeError"
                                              : "Survived"));
                                    return (() {
                                      final _l300 =
                                          (((state.verdict2 == "Killed") ||
                                              (_p2 == "Killed"))
                                          ? "Killed"
                                          : (((state.verdict2 ==
                                                        "RuntimeError") ||
                                                    (_p2 == "RuntimeError"))
                                                ? "RuntimeError"
                                                : "Survived"));
                                      return (() {
                                        final _l301 = (_l296
                                            ? _p2
                                            : (state.allShards
                                                  ? _l299
                                                  : "Survived"));
                                        return (() {
                                          final _l302 = (_l296
                                              ? _p2
                                              : (state.allShards
                                                    ? _l300
                                                    : "Survived"));
                                          return (() {
                                            final _ = ((_p0 != "j1")
                                                ? state.verdict1
                                                : ((state.phase1 == "settled")
                                                      ? state.verdict1
                                                      : (_l297
                                                            ? _l301
                                                            : _l299)));
                                            return (() {
                                              final _ = ((_p0 != "j2")
                                                  ? state.verdict2
                                                  : ((state.phase2 == "settled")
                                                        ? state.verdict2
                                                        : (_l298
                                                              ? _l302
                                                              : _l300)));
                                              return (() {
                                                final _ =
                                                    ((_p0 == "j1") && _l297);
                                                return (() {
                                                  final _ =
                                                      ((_p0 == "j2") && _l298);
                                                  return state
                                                      .flightAtDeadline2;
                                                })();
                                              })();
                                            })();
                                          })();
                                        })();
                                      })();
                                    })();
                                  })();
                                })();
                              })();
                            })();
                          })();
                        })();
                      })();
                    })();
                  })();
                })();
              })();
            })(),
          ),
        );
      case StopAtDeadline():
        if (!(!(state.deadline))) {
          return const Rejected();
        }
        return Applied(
          ShardedSchedulerState(
            allShards: state.allShards,
            phase1: state.phase1,
            phase2: state.phase2,
            nextShard1: state.nextShard1,
            nextShard2: state.nextShard2,
            started1: state.started1,
            started2: state.started2,
            inFlight1: state.inFlight1,
            inFlight2: state.inFlight2,
            seen1: state.seen1,
            seen2: state.seen2,
            verdict1: state.verdict1,
            verdict2: state.verdict2,
            settled1: state.settled1,
            settled2: state.settled2,
            settleCount1: state.settleCount1,
            settleCount2: state.settleCount2,
            deadline: true,
            flightAtDeadline1: state.inFlight1,
            flightAtDeadline2: state.inFlight2,
          ),
        );
    }
  }
}
