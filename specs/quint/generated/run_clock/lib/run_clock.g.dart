// GENERATED CODE - DO NOT MODIFY BY HAND.
// mainFile: specs/quint/run_clock.qnt
// quintVersion: 0.35.1
// irVersion: 0.2
// generatorVersion: 0.1.0
// fingerprint: 2fe4d0182e38d13b7b88d50a79e74722caa0ec2be9fbdeca4369e7ab869f850b
// ignore_for_file: dead_code, no_leading_underscores_for_local_identifiers

final budget = BigInt.parse('3');

final stallBudget = BigInt.parse('2');

final loadLimit = BigInt.parse('3');

final fileCount = BigInt.parse('2');

final class RunClockState {
  const RunClockState({
    required this.countLoading,
    required this.loading,
    required this.activeFiles,
    required this.endedFiles,
    required this.remaining,
    required this.stallRemaining,
    required this.loadTicks,
    required this.budgetAtLoad,
    required this.expired,
    required this.expiryCount,
  });
  final bool countLoading;
  final bool loading;
  final BigInt activeFiles;
  final BigInt endedFiles;
  final BigInt remaining;
  final BigInt stallRemaining;
  final BigInt loadTicks;
  final BigInt budgetAtLoad;
  final bool expired;
  final BigInt expiryCount;
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RunClockState &&
          other.countLoading == countLoading &&
          other.loading == loading &&
          other.activeFiles == activeFiles &&
          other.endedFiles == endedFiles &&
          other.remaining == remaining &&
          other.stallRemaining == stallRemaining &&
          other.loadTicks == loadTicks &&
          other.budgetAtLoad == budgetAtLoad &&
          other.expired == expired &&
          other.expiryCount == expiryCount;
  @override
  int get hashCode => Object.hashAll([
    countLoading,
    loading,
    activeFiles,
    endedFiles,
    remaining,
    stallRemaining,
    loadTicks,
    budgetAtLoad,
    expired,
    expiryCount,
  ]);
  @override
  String toString() =>
      'RunClockState(countLoading: $countLoading, loading: $loading, activeFiles: $activeFiles, endedFiles: $endedFiles, remaining: $remaining, stallRemaining: $stallRemaining, loadTicks: $loadTicks, budgetAtLoad: $budgetAtLoad, expired: $expired, expiryCount: $expiryCount)';
}

sealed class RunClockEvent {
  const RunClockEvent();
}

final class Configure extends RunClockEvent {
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

final class LoadFile extends RunClockEvent {
  const LoadFile();
  @override
  bool operator ==(Object other) => identical(this, other) || other is LoadFile;
  @override
  int get hashCode => Object.hashAll([]);
  @override
  String toString() => 'LoadFile()';
}

final class FinishFile extends RunClockEvent {
  const FinishFile();
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is FinishFile;
  @override
  int get hashCode => Object.hashAll([]);
  @override
  String toString() => 'FinishFile()';
}

final class Progress extends RunClockEvent {
  const Progress();
  @override
  bool operator ==(Object other) => identical(this, other) || other is Progress;
  @override
  int get hashCode => Object.hashAll([]);
  @override
  String toString() => 'Progress()';
}

final class TickLoading extends RunClockEvent {
  const TickLoading();
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is TickLoading;
  @override
  int get hashCode => Object.hashAll([]);
  @override
  String toString() => 'TickLoading()';
}

final class TickExecuting extends RunClockEvent {
  const TickExecuting();
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is TickExecuting;
  @override
  int get hashCode => Object.hashAll([]);
  @override
  String toString() => 'TickExecuting()';
}

sealed class RunClockTransition {
  const RunClockTransition();
}

final class Applied extends RunClockTransition {
  const Applied(this.state);
  final RunClockState state;
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is Applied && other.state == state;
  @override
  int get hashCode => Object.hashAll([state]);
  @override
  String toString() => 'Applied(state: $state)';
}

final class Rejected extends RunClockTransition {
  const Rejected();
  @override
  bool operator ==(Object other) => identical(this, other) || other is Rejected;
  @override
  int get hashCode => Object.hashAll([]);
  @override
  String toString() => 'Rejected()';
}

final class RunClockMachine {
  const RunClockMachine();
  RunClockState initial() => RunClockState(
    countLoading: false,
    loading: true,
    activeFiles: BigInt.zero,
    endedFiles: BigInt.zero,
    remaining: budget,
    stallRemaining: stallBudget,
    loadTicks: BigInt.zero,
    budgetAtLoad: budget,
    expired: false,
    expiryCount: BigInt.zero,
  );
  RunClockTransition reduce(RunClockState state, RunClockEvent event) {
    switch (event) {
      case Configure(flag: final _p0):
        if (!(((((!(state.expired) && state.loading) &&
                    (state.activeFiles == BigInt.zero)) &&
                (state.endedFiles == BigInt.zero)) &&
            (state.loadTicks == BigInt.zero)))) {
          return const Rejected();
        }
        return Applied(
          RunClockState(
            countLoading: _p0,
            loading: state.loading,
            activeFiles: state.activeFiles,
            endedFiles: state.endedFiles,
            remaining: state.remaining,
            stallRemaining: state.stallRemaining,
            loadTicks: state.loadTicks,
            budgetAtLoad: state.budgetAtLoad,
            expired: state.expired,
            expiryCount: state.expiryCount,
          ),
        );
      case LoadFile():
        if (!((!(state.expired) &&
            ((state.activeFiles + state.endedFiles) < fileCount)))) {
          return const Rejected();
        }
        return Applied(
          RunClockState(
            countLoading: state.countLoading,
            loading: false,
            activeFiles: (state.activeFiles + BigInt.one),
            endedFiles: state.endedFiles,
            remaining: state.remaining,
            stallRemaining: ((state.countLoading || !(state.loading))
                ? state.stallRemaining
                : stallBudget),
            loadTicks: BigInt.zero,
            budgetAtLoad: state.budgetAtLoad,
            expired: state.expired,
            expiryCount: state.expiryCount,
          ),
        );
      case FinishFile():
        if (!(((!(state.expired) && !(state.loading)) &&
            (state.activeFiles > BigInt.zero)))) {
          return const Rejected();
        }
        return Applied(
          RunClockState(
            countLoading: state.countLoading,
            activeFiles: (state.activeFiles - BigInt.one),
            endedFiles: (state.endedFiles + BigInt.one),
            loading:
                ((state.activeFiles == BigInt.one) &&
                ((state.endedFiles + BigInt.one) < fileCount)),
            budgetAtLoad:
                (((state.activeFiles == BigInt.one) &&
                    ((state.endedFiles + BigInt.one) < fileCount))
                ? state.remaining
                : state.budgetAtLoad),
            loadTicks:
                (((state.activeFiles == BigInt.one) &&
                    ((state.endedFiles + BigInt.one) < fileCount))
                ? BigInt.zero
                : state.loadTicks),
            remaining: state.remaining,
            stallRemaining: state.stallRemaining,
            expired: state.expired,
            expiryCount: state.expiryCount,
          ),
        );
      case Progress():
        if (!((!(state.expired) && !(state.loading)))) {
          return const Rejected();
        }
        return Applied(
          RunClockState(
            countLoading: state.countLoading,
            loading: state.loading,
            activeFiles: state.activeFiles,
            endedFiles: state.endedFiles,
            remaining: state.remaining,
            stallRemaining: stallBudget,
            loadTicks: state.loadTicks,
            budgetAtLoad: state.budgetAtLoad,
            expired: state.expired,
            expiryCount: state.expiryCount,
          ),
        );
      case TickLoading():
        if (!(((() {
              final _ = (state.countLoading
                  ? ((state.remaining <= BigInt.one) ||
                        (state.stallRemaining <= BigInt.one))
                  : ((state.loadTicks + BigInt.one) >= loadLimit));
              return !(state.expired);
            })() &&
            (() {
              final _ = (state.countLoading
                  ? ((state.remaining <= BigInt.one) ||
                        (state.stallRemaining <= BigInt.one))
                  : ((state.loadTicks + BigInt.one) >= loadLimit));
              return state.loading;
            })()))) {
          return const Rejected();
        }
        return Applied(
          RunClockState(
            countLoading: (() {
              final _ = (state.countLoading
                  ? ((state.remaining <= BigInt.one) ||
                        (state.stallRemaining <= BigInt.one))
                  : ((state.loadTicks + BigInt.one) >= loadLimit));
              return state.countLoading;
            })(),
            loading: (() {
              final _ = (state.countLoading
                  ? ((state.remaining <= BigInt.one) ||
                        (state.stallRemaining <= BigInt.one))
                  : ((state.loadTicks + BigInt.one) >= loadLimit));
              return state.loading;
            })(),
            activeFiles: (() {
              final _ = (state.countLoading
                  ? ((state.remaining <= BigInt.one) ||
                        (state.stallRemaining <= BigInt.one))
                  : ((state.loadTicks + BigInt.one) >= loadLimit));
              return state.activeFiles;
            })(),
            endedFiles: (() {
              final _ = (state.countLoading
                  ? ((state.remaining <= BigInt.one) ||
                        (state.stallRemaining <= BigInt.one))
                  : ((state.loadTicks + BigInt.one) >= loadLimit));
              return state.endedFiles;
            })(),
            loadTicks: (() {
              final _ = (state.countLoading
                  ? ((state.remaining <= BigInt.one) ||
                        (state.stallRemaining <= BigInt.one))
                  : ((state.loadTicks + BigInt.one) >= loadLimit));
              return (state.loadTicks + BigInt.one);
            })(),
            remaining: (() {
              final _ = (state.countLoading
                  ? ((state.remaining <= BigInt.one) ||
                        (state.stallRemaining <= BigInt.one))
                  : ((state.loadTicks + BigInt.one) >= loadLimit));
              return (state.countLoading
                  ? ((state.remaining == BigInt.zero)
                        ? BigInt.zero
                        : (state.remaining - BigInt.one))
                  : state.remaining);
            })(),
            stallRemaining: (() {
              final _ = (state.countLoading
                  ? ((state.remaining <= BigInt.one) ||
                        (state.stallRemaining <= BigInt.one))
                  : ((state.loadTicks + BigInt.one) >= loadLimit));
              return (state.countLoading
                  ? ((state.stallRemaining == BigInt.zero)
                        ? BigInt.zero
                        : (state.stallRemaining - BigInt.one))
                  : state.stallRemaining);
            })(),
            budgetAtLoad: (() {
              final _ = (state.countLoading
                  ? ((state.remaining <= BigInt.one) ||
                        (state.stallRemaining <= BigInt.one))
                  : ((state.loadTicks + BigInt.one) >= loadLimit));
              return state.budgetAtLoad;
            })(),
            expired: (() {
              final _l0 = (state.countLoading
                  ? ((state.remaining <= BigInt.one) ||
                        (state.stallRemaining <= BigInt.one))
                  : ((state.loadTicks + BigInt.one) >= loadLimit));
              return _l0;
            })(),
            expiryCount: (() {
              final _l1 = (state.countLoading
                  ? ((state.remaining <= BigInt.one) ||
                        (state.stallRemaining <= BigInt.one))
                  : ((state.loadTicks + BigInt.one) >= loadLimit));
              return (_l1
                  ? (state.expiryCount + BigInt.one)
                  : state.expiryCount);
            })(),
          ),
        );
      case TickExecuting():
        if (!((!(state.expired) && !(state.loading)))) {
          return const Rejected();
        }
        return Applied(
          RunClockState(
            countLoading: state.countLoading,
            loading: state.loading,
            activeFiles: state.activeFiles,
            endedFiles: state.endedFiles,
            remaining: ((state.remaining == BigInt.zero)
                ? BigInt.zero
                : (state.remaining - BigInt.one)),
            stallRemaining: ((state.stallRemaining == BigInt.zero)
                ? BigInt.zero
                : (state.stallRemaining - BigInt.one)),
            loadTicks: state.loadTicks,
            budgetAtLoad: state.budgetAtLoad,
            expired:
                ((state.remaining <= BigInt.one) ||
                (state.stallRemaining <= BigInt.one)),
            expiryCount:
                (((state.remaining <= BigInt.one) ||
                    (state.stallRemaining <= BigInt.one))
                ? (state.expiryCount + BigInt.one)
                : state.expiryCount),
          ),
        );
    }
  }
}
