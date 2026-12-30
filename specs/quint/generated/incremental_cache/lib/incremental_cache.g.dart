// GENERATED CODE - DO NOT MODIFY BY HAND.
// mainFile: specs/quint/incremental_cache.qnt
// quintVersion: 0.35.1
// irVersion: 0.2
// generatorVersion: 0.1.0
// fingerprint: 90436652f0136dff884e5f7053464200137a101e9a9e1f8eba5251275f730af9
// ignore_for_file: dead_code, no_leading_underscores_for_local_identifiers

String expectedFor(String version, String key) => ((version == "v1")
    ? ((key == "k1") ? "Survived" : "Killed")
    : ((key == "k1") ? "Killed" : "Survived"));

final class IncrementalCacheState {
  const IncrementalCacheState({
    required this.promoted1,
    required this.promoted2,
    required this.awaitingFinish,
    required this.inputVersion,
    required this.stored1v1,
    required this.stored1v2,
    required this.stored2v1,
    required this.stored2v2,
    required this.result1,
    required this.result2,
    required this.reused1,
    required this.reused2,
    required this.temporary1,
    required this.temporary2,
    required this.snapshot1,
    required this.snapshot2,
    required this.snapshotInput,
    required this.crashed,
    required this.resumed,
  });
  final bool promoted1;
  final bool promoted2;
  final bool awaitingFinish;
  final String inputVersion;
  final String stored1v1;
  final String stored1v2;
  final String stored2v1;
  final String stored2v2;
  final String result1;
  final String result2;
  final bool reused1;
  final bool reused2;
  final String temporary1;
  final String temporary2;
  final String snapshot1;
  final String snapshot2;
  final String snapshotInput;
  final bool crashed;
  final bool resumed;
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncrementalCacheState &&
          other.promoted1 == promoted1 &&
          other.promoted2 == promoted2 &&
          other.awaitingFinish == awaitingFinish &&
          other.inputVersion == inputVersion &&
          other.stored1v1 == stored1v1 &&
          other.stored1v2 == stored1v2 &&
          other.stored2v1 == stored2v1 &&
          other.stored2v2 == stored2v2 &&
          other.result1 == result1 &&
          other.result2 == result2 &&
          other.reused1 == reused1 &&
          other.reused2 == reused2 &&
          other.temporary1 == temporary1 &&
          other.temporary2 == temporary2 &&
          other.snapshot1 == snapshot1 &&
          other.snapshot2 == snapshot2 &&
          other.snapshotInput == snapshotInput &&
          other.crashed == crashed &&
          other.resumed == resumed;
  @override
  int get hashCode => Object.hashAll([
    promoted1,
    promoted2,
    awaitingFinish,
    inputVersion,
    stored1v1,
    stored1v2,
    stored2v1,
    stored2v2,
    result1,
    result2,
    reused1,
    reused2,
    temporary1,
    temporary2,
    snapshot1,
    snapshot2,
    snapshotInput,
    crashed,
    resumed,
  ]);
  @override
  String toString() =>
      'IncrementalCacheState(promoted1: $promoted1, promoted2: $promoted2, awaitingFinish: $awaitingFinish, inputVersion: $inputVersion, stored1v1: $stored1v1, stored1v2: $stored1v2, stored2v1: $stored2v1, stored2v2: $stored2v2, result1: $result1, result2: $result2, reused1: $reused1, reused2: $reused2, temporary1: $temporary1, temporary2: $temporary2, snapshot1: $snapshot1, snapshot2: $snapshot2, snapshotInput: $snapshotInput, crashed: $crashed, resumed: $resumed)';
}

sealed class IncrementalCacheEvent {
  const IncrementalCacheEvent();
}

final class RunKey extends IncrementalCacheEvent {
  const RunKey({required this.key});
  final String key;
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is RunKey && other.key == key;
  @override
  int get hashCode => Object.hashAll([key]);
  @override
  String toString() => 'RunKey(key: $key)';
}

final class Save extends IncrementalCacheEvent {
  const Save({required this.key});
  final String key;
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is Save && other.key == key;
  @override
  int get hashCode => Object.hashAll([key]);
  @override
  String toString() => 'Save(key: $key)';
}

final class ChangeInput extends IncrementalCacheEvent {
  const ChangeInput({required this.version});
  final String version;
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChangeInput && other.version == version;
  @override
  int get hashCode => Object.hashAll([version]);
  @override
  String toString() => 'ChangeInput(version: $version)';
}

final class Crash extends IncrementalCacheEvent {
  const Crash();
  @override
  bool operator ==(Object other) => identical(this, other) || other is Crash;
  @override
  int get hashCode => Object.hashAll([]);
  @override
  String toString() => 'Crash()';
}

final class Resume extends IncrementalCacheEvent {
  const Resume();
  @override
  bool operator ==(Object other) => identical(this, other) || other is Resume;
  @override
  int get hashCode => Object.hashAll([]);
  @override
  String toString() => 'Resume()';
}

final class BuildTemporary extends IncrementalCacheEvent {
  const BuildTemporary();
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is BuildTemporary;
  @override
  int get hashCode => Object.hashAll([]);
  @override
  String toString() => 'BuildTemporary()';
}

final class Publish extends IncrementalCacheEvent {
  const Publish();
  @override
  bool operator ==(Object other) => identical(this, other) || other is Publish;
  @override
  int get hashCode => Object.hashAll([]);
  @override
  String toString() => 'Publish()';
}

final class Finish extends IncrementalCacheEvent {
  const Finish();
  @override
  bool operator ==(Object other) => identical(this, other) || other is Finish;
  @override
  int get hashCode => Object.hashAll([]);
  @override
  String toString() => 'Finish()';
}

sealed class IncrementalCacheTransition {
  const IncrementalCacheTransition();
}

final class Applied extends IncrementalCacheTransition {
  const Applied(this.state);
  final IncrementalCacheState state;
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is Applied && other.state == state;
  @override
  int get hashCode => Object.hashAll([state]);
  @override
  String toString() => 'Applied(state: $state)';
}

final class Rejected extends IncrementalCacheTransition {
  const Rejected();
  @override
  bool operator ==(Object other) => identical(this, other) || other is Rejected;
  @override
  int get hashCode => Object.hashAll([]);
  @override
  String toString() => 'Rejected()';
}

final class IncrementalCacheMachine {
  const IncrementalCacheMachine();
  IncrementalCacheState initial() => IncrementalCacheState(
    promoted1: false,
    promoted2: false,
    awaitingFinish: false,
    inputVersion: "v1",
    stored1v1: "None",
    stored1v2: "None",
    stored2v1: "None",
    stored2v2: "None",
    result1: "None",
    result2: "None",
    reused1: false,
    reused2: false,
    temporary1: "None",
    temporary2: "None",
    snapshot1: "None",
    snapshot2: "None",
    snapshotInput: "None",
    crashed: false,
    resumed: false,
  );
  IncrementalCacheTransition reduce(
    IncrementalCacheState state,
    IncrementalCacheEvent event,
  ) {
    switch (event) {
      case RunKey(key: final _p0):
        if (!((!(state.crashed) &&
            (((_p0 == "k1") && (state.result1 == "None")) ||
                ((_p0 == "k2") && (state.result2 == "None")))))) {
          return const Rejected();
        }
        return Applied(
          IncrementalCacheState(
            promoted1: state.promoted1,
            promoted2: state.promoted2,
            awaitingFinish: state.awaitingFinish,
            inputVersion: state.inputVersion,
            stored1v1: state.stored1v1,
            stored1v2: state.stored1v2,
            stored2v1: state.stored2v1,
            stored2v2: state.stored2v2,
            result1: ((_p0 == "k1")
                ? expectedFor(state.inputVersion, "k1")
                : state.result1),
            result2: ((_p0 == "k2")
                ? expectedFor(state.inputVersion, "k2")
                : state.result2),
            reused1: state.reused1,
            reused2: state.reused2,
            temporary1: state.temporary1,
            temporary2: state.temporary2,
            snapshot1: state.snapshot1,
            snapshot2: state.snapshot2,
            snapshotInput: state.snapshotInput,
            crashed: state.crashed,
            resumed: state.resumed,
          ),
        );
      case Save(key: final _p0):
        if (!((!(state.crashed) &&
            (((_p0 == "k1") && (state.result1 != "None")) ||
                ((_p0 == "k2") && (state.result2 != "None")))))) {
          return const Rejected();
        }
        return Applied(
          IncrementalCacheState(
            promoted1: (state.promoted1 || (_p0 == "k1")),
            promoted2: (state.promoted2 || (_p0 == "k2")),
            awaitingFinish: state.awaitingFinish,
            inputVersion: state.inputVersion,
            stored1v1: (((_p0 == "k1") && (state.inputVersion == "v1"))
                ? state.result1
                : state.stored1v1),
            stored1v2: (((_p0 == "k1") && (state.inputVersion == "v2"))
                ? state.result1
                : state.stored1v2),
            stored2v1: (((_p0 == "k2") && (state.inputVersion == "v1"))
                ? state.result2
                : state.stored2v1),
            stored2v2: (((_p0 == "k2") && (state.inputVersion == "v2"))
                ? state.result2
                : state.stored2v2),
            result1: state.result1,
            result2: state.result2,
            reused1: state.reused1,
            reused2: state.reused2,
            temporary1: state.temporary1,
            temporary2: state.temporary2,
            snapshot1: state.snapshot1,
            snapshot2: state.snapshot2,
            snapshotInput: state.snapshotInput,
            crashed: state.crashed,
            resumed: state.resumed,
          ),
        );
      case ChangeInput(version: final _p0):
        if (!((_p0 != state.inputVersion))) {
          return const Rejected();
        }
        return Applied(
          IncrementalCacheState(
            promoted1: false,
            promoted2: false,
            awaitingFinish: false,
            inputVersion: _p0,
            stored1v1: state.stored1v1,
            stored1v2: state.stored1v2,
            stored2v1: state.stored2v1,
            stored2v2: state.stored2v2,
            result1: "None",
            result2: "None",
            reused1: false,
            reused2: false,
            temporary1: "None",
            temporary2: "None",
            snapshot1: state.snapshot1,
            snapshot2: state.snapshot2,
            snapshotInput: state.snapshotInput,
            crashed: false,
            resumed: false,
          ),
        );
      case Crash():
        if (!(!(state.crashed))) {
          return const Rejected();
        }
        return Applied(
          IncrementalCacheState(
            promoted1: false,
            promoted2: false,
            awaitingFinish: false,
            inputVersion: state.inputVersion,
            stored1v1: state.stored1v1,
            stored1v2: state.stored1v2,
            stored2v1: state.stored2v1,
            stored2v2: state.stored2v2,
            result1: "None",
            result2: "None",
            reused1: false,
            reused2: false,
            temporary1: "None",
            temporary2: "None",
            snapshot1: state.snapshot1,
            snapshot2: state.snapshot2,
            snapshotInput: state.snapshotInput,
            crashed: true,
            resumed: false,
          ),
        );
      case Resume():
        if (!(state.crashed)) {
          return const Rejected();
        }
        return Applied(
          IncrementalCacheState(
            promoted1: ((state.inputVersion == "v1")
                ? (state.stored1v1 != "None")
                : (state.stored1v2 != "None")),
            promoted2: ((state.inputVersion == "v1")
                ? (state.stored2v1 != "None")
                : (state.stored2v2 != "None")),
            awaitingFinish: state.awaitingFinish,
            inputVersion: state.inputVersion,
            stored1v1: state.stored1v1,
            stored1v2: state.stored1v2,
            stored2v1: state.stored2v1,
            stored2v2: state.stored2v2,
            result1: ((state.inputVersion == "v1")
                ? state.stored1v1
                : state.stored1v2),
            result2: ((state.inputVersion == "v1")
                ? state.stored2v1
                : state.stored2v2),
            reused1: ((state.inputVersion == "v1")
                ? (state.stored1v1 != "None")
                : (state.stored1v2 != "None")),
            reused2: ((state.inputVersion == "v1")
                ? (state.stored2v1 != "None")
                : (state.stored2v2 != "None")),
            temporary1: state.temporary1,
            temporary2: state.temporary2,
            snapshot1: state.snapshot1,
            snapshot2: state.snapshot2,
            snapshotInput: state.snapshotInput,
            crashed: false,
            resumed: true,
          ),
        );
      case BuildTemporary():
        if (!((!(state.crashed) &&
            ((state.result1 != "None") && (state.result2 != "None"))))) {
          return const Rejected();
        }
        return Applied(
          IncrementalCacheState(
            promoted1: state.promoted1,
            promoted2: state.promoted2,
            awaitingFinish: state.awaitingFinish,
            inputVersion: state.inputVersion,
            stored1v1: state.stored1v1,
            stored1v2: state.stored1v2,
            stored2v1: state.stored2v1,
            stored2v2: state.stored2v2,
            result1: state.result1,
            result2: state.result2,
            reused1: state.reused1,
            reused2: state.reused2,
            temporary1: state.result1,
            temporary2: state.result2,
            snapshot1: state.snapshot1,
            snapshot2: state.snapshot2,
            snapshotInput: state.snapshotInput,
            crashed: state.crashed,
            resumed: state.resumed,
          ),
        );
      case Publish():
        if (!((!(state.crashed) &&
            ((((state.temporary1 != "None") && (state.temporary2 != "None")) &&
                    (state.temporary1 ==
                        expectedFor(state.inputVersion, "k1"))) &&
                (state.temporary2 ==
                    expectedFor(state.inputVersion, "k2")))))) {
          return const Rejected();
        }
        return Applied(
          IncrementalCacheState(
            promoted1: state.promoted1,
            promoted2: state.promoted2,
            awaitingFinish: true,
            inputVersion: state.inputVersion,
            stored1v1: state.stored1v1,
            stored1v2: state.stored1v2,
            stored2v1: state.stored2v1,
            stored2v2: state.stored2v2,
            result1: state.result1,
            result2: state.result2,
            reused1: state.reused1,
            reused2: state.reused2,
            temporary1: state.temporary1,
            temporary2: state.temporary2,
            snapshot1: state.temporary1,
            snapshot2: state.temporary2,
            snapshotInput: state.inputVersion,
            crashed: state.crashed,
            resumed: state.resumed,
          ),
        );
      case Finish():
        if (!(state.awaitingFinish)) {
          return const Rejected();
        }
        return Applied(
          IncrementalCacheState(
            promoted1: false,
            promoted2: false,
            awaitingFinish: false,
            inputVersion: state.inputVersion,
            stored1v1: ((state.promoted1 && (state.inputVersion == "v1"))
                ? "None"
                : state.stored1v1),
            stored1v2: ((state.promoted1 && (state.inputVersion == "v2"))
                ? "None"
                : state.stored1v2),
            stored2v1: ((state.promoted2 && (state.inputVersion == "v1"))
                ? "None"
                : state.stored2v1),
            stored2v2: ((state.promoted2 && (state.inputVersion == "v2"))
                ? "None"
                : state.stored2v2),
            result1: state.result1,
            result2: state.result2,
            reused1: state.reused1,
            reused2: state.reused2,
            temporary1: state.temporary1,
            temporary2: state.temporary2,
            snapshot1: state.snapshot1,
            snapshot2: state.snapshot2,
            snapshotInput: state.snapshotInput,
            crashed: state.crashed,
            resumed: state.resumed,
          ),
        );
    }
  }
}
