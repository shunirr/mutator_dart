// GENERATED CODE - DO NOT MODIFY BY HAND.
// mainFile: specs/quint/incremental_cache.qnt
// quintVersion: 0.35.1
// irVersion: 0.2
// generatorVersion: 0.1.0
// fingerprint: 3b7a06aeae7e91ab97421a80409aa5a94055e08198d7dd4c019b77c7f726a766
// ignore_for_file: dead_code, no_leading_underscores_for_local_identifiers

String expectedFor(String version, String key) => ((version == "v1")
    ? ((key == "k1") ? "Survived" : "Killed")
    : ((key == "k1") ? "Killed" : "Survived"));

final class IncrementalCacheState {
  const IncrementalCacheState({
    required this.inputVersion,
    required this.checkpoint1,
    required this.checkpoint2,
    required this.checkpointed1,
    required this.checkpointed2,
    required this.savedInput1,
    required this.savedInput2,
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
  final String inputVersion;
  final String checkpoint1;
  final String checkpoint2;
  final bool checkpointed1;
  final bool checkpointed2;
  final String savedInput1;
  final String savedInput2;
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
          other.inputVersion == inputVersion &&
          other.checkpoint1 == checkpoint1 &&
          other.checkpoint2 == checkpoint2 &&
          other.checkpointed1 == checkpointed1 &&
          other.checkpointed2 == checkpointed2 &&
          other.savedInput1 == savedInput1 &&
          other.savedInput2 == savedInput2 &&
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
    inputVersion,
    checkpoint1,
    checkpoint2,
    checkpointed1,
    checkpointed2,
    savedInput1,
    savedInput2,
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
      'IncrementalCacheState(inputVersion: $inputVersion, checkpoint1: $checkpoint1, checkpoint2: $checkpoint2, checkpointed1: $checkpointed1, checkpointed2: $checkpointed2, savedInput1: $savedInput1, savedInput2: $savedInput2, stored1v1: $stored1v1, stored1v2: $stored1v2, stored2v1: $stored2v1, stored2v2: $stored2v2, result1: $result1, result2: $result2, reused1: $reused1, reused2: $reused2, temporary1: $temporary1, temporary2: $temporary2, snapshot1: $snapshot1, snapshot2: $snapshot2, snapshotInput: $snapshotInput, crashed: $crashed, resumed: $resumed)';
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
    inputVersion: "v1",
    checkpoint1: "Survived",
    checkpoint2: "Survived",
    checkpointed1: false,
    checkpointed2: false,
    savedInput1: "None",
    savedInput2: "None",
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
            inputVersion: state.inputVersion,
            checkpoint1: state.checkpoint1,
            checkpoint2: state.checkpoint2,
            checkpointed1: state.checkpointed1,
            checkpointed2: state.checkpointed2,
            savedInput1: state.savedInput1,
            savedInput2: state.savedInput2,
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
            inputVersion: state.inputVersion,
            checkpoint1: ((_p0 == "k1") ? state.result1 : state.checkpoint1),
            checkpoint2: ((_p0 == "k2") ? state.result2 : state.checkpoint2),
            checkpointed1: ((_p0 == "k1") ? true : state.checkpointed1),
            checkpointed2: ((_p0 == "k2") ? true : state.checkpointed2),
            savedInput1: ((_p0 == "k1")
                ? state.inputVersion
                : state.savedInput1),
            savedInput2: ((_p0 == "k2")
                ? state.inputVersion
                : state.savedInput2),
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
            inputVersion: _p0,
            checkpoint1: state.checkpoint1,
            checkpoint2: state.checkpoint2,
            checkpointed1: state.checkpointed1,
            checkpointed2: state.checkpointed2,
            savedInput1: state.savedInput1,
            savedInput2: state.savedInput2,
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
            inputVersion: state.inputVersion,
            checkpoint1: state.checkpoint1,
            checkpoint2: state.checkpoint2,
            checkpointed1: state.checkpointed1,
            checkpointed2: state.checkpointed2,
            savedInput1: state.savedInput1,
            savedInput2: state.savedInput2,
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
            inputVersion: state.inputVersion,
            checkpoint1: state.checkpoint1,
            checkpoint2: state.checkpoint2,
            checkpointed1: state.checkpointed1,
            checkpointed2: state.checkpointed2,
            savedInput1: state.savedInput1,
            savedInput2: state.savedInput2,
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
            inputVersion: state.inputVersion,
            checkpoint1: state.checkpoint1,
            checkpoint2: state.checkpoint2,
            checkpointed1: state.checkpointed1,
            checkpointed2: state.checkpointed2,
            savedInput1: state.savedInput1,
            savedInput2: state.savedInput2,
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
            inputVersion: state.inputVersion,
            checkpoint1: state.checkpoint1,
            checkpoint2: state.checkpoint2,
            checkpointed1: state.checkpointed1,
            checkpointed2: state.checkpointed2,
            savedInput1: state.savedInput1,
            savedInput2: state.savedInput2,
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
    }
  }
}
