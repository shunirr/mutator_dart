// ignore_for_file: avoid_relative_lib_imports

import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:mutator_dart/src/cache/snapshot_store.dart';
import 'package:mutator_dart/src/core/runner_contract.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/exec/checkpoint.dart';
import 'package:mutator_dart/src/exec/run_clock.dart';
import 'package:mutator_dart/src/exec/shard_scheduler.dart';
import 'package:mutator_dart/src/exec/tally.dart';
import 'package:path/path.dart' as p;
import 'package:qntgen_mbt/qntgen_mbt.dart' as mbt;
import 'package:test/test.dart';

import '../../specs/quint/generated/incremental_cache/lib/incremental_cache.g.dart'
    as cache_qnt;
import '../../specs/quint/generated/incremental_cache/test/incremental_cache.mbt.g.dart'
    as cache_mbt;
import '../../specs/quint/generated/run_clock/lib/run_clock.g.dart'
    as clock_qnt;
import '../../specs/quint/generated/run_clock/test/run_clock.mbt.g.dart'
    as clock_mbt;
import '../../specs/quint/generated/sharded_scheduler/lib/sharded_scheduler.g.dart'
    as scheduler_qnt;
import '../../specs/quint/generated/sharded_scheduler/test/sharded_scheduler.mbt.g.dart'
    as scheduler_mbt;

void main() {
  final clockTraceDir = Platform.environment['QUINT_MBT_TRACE_DIR_RUN_CLOCK'];
  final cacheTraceDir =
      Platform.environment['QUINT_MBT_TRACE_DIR_INCREMENTAL_CACHE'];
  final schedulerTraceDir =
      Platform.environment['QUINT_MBT_TRACE_DIR_SHARDED_SCHEDULER'];

  test('overlapping suites share the running stall deadline', () {
    fakeAsync((async) {
      final driver = _ProductionRunClockDriver(async);
      mbt.expectMbtConformanceInDirectory(
        Directory('test/formal/traces/run_clock'),
        driver,
        requireSteps: true,
      );
      driver.close();
    });
  });
  test('official run_clock traces drive the production RunClock', () {
    fakeAsync((async) {
      final driver = _ProductionRunClockDriver(async);
      mbt.expectMbtConformanceInDirectory(
        Directory(clockTraceDir!),
        driver,
        expectedActions: const {
          'configure',
          'loadFile',
          'finishFile',
          'progress',
          'tickLoading',
          'tickExecuting',
        },
        requireCoverage: true,
        requireSteps: true,
      );
      driver.close();
    });
  }, skip: clockTraceDir == null);

  for (final (name, open) in [
    ('JSONL', JsonlCheckpoint.new),
    ('SQLite', SqliteCheckpoint.new),
  ]) {
    test('$name resumes crashes before and after checkpoint finish', () {
      final driver = _ProductionIncrementalCacheDriver(open);
      addTearDown(driver.close);
      mbt.expectMbtConformanceInDirectory(
        Directory('test/formal/traces/incremental_cache'),
        driver,
        requireSteps: true,
      );
    });
    test(
      'official incremental_cache traces drive checkpoint and snapshot code ($name)',
      () {
        final driver = _ProductionIncrementalCacheDriver(open);
        addTearDown(driver.close);
        mbt.expectMbtConformanceInDirectory(
          Directory(cacheTraceDir!),
          driver,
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
          requireCoverage: true,
          requireSteps: true,
        );
      },
      skip: cacheTraceDir == null,
    );
  }

  test('official sharded_scheduler traces drive production runSharded', () {
    fakeAsync((async) {
      final driver = _ProductionShardedSchedulerDriver(async);
      addTearDown(driver.close);
      mbt.expectMbtConformanceInDirectory(
        Directory(schedulerTraceDir!),
        driver,
        expectedActions: const {
          'configure',
          'beginPrecheck',
          'finishPrecheck',
          'readyWithoutPrecheck',
          'startShard',
          'completeShard',
          'stopAtDeadline',
        },
        requireCoverage: true,
        requireSteps: true,
      );
    });
  }, skip: schedulerTraceDir == null);
}

final class _ProductionRunClockState {
  const _ProductionRunClockState({
    required this.model,
    required this.clock,
    required this.expiry,
    required this.activeFiles,
    required this.endedFiles,
    required this.nextFile,
    required this.loadStartedAtMs,
    required this.budgetAtLoad,
  });

  final clock_qnt.RunClockState model;
  final RunClock? clock;
  final _ExpirySignal expiry;
  final Set<String> activeFiles;
  final int endedFiles;
  final int nextFile;
  final int? loadStartedAtMs;
  final int budgetAtLoad;
}

final class _ExpirySignal {
  bool value = false;
}

final class _ProductionRunClockDriver
    implements
        mbt.ReplayDriver<_ProductionRunClockState, clock_qnt.RunClockEvent> {
  _ProductionRunClockDriver(this.async);

  final FakeAsync async;
  RunClock? _previousClock;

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
  _ProductionRunClockState initial() {
    _previousClock?.stop();
    _expiry = _ExpirySignal();
    return _ProductionRunClockState(
      model: const clock_qnt.RunClockMachine().initial(),
      clock: _newClock(false, _expiry),
      expiry: _expiry,
      activeFiles: const {},
      endedFiles: 0,
      nextFile: 0,
      loadStartedAtMs: async.elapsed.inMilliseconds,
      budgetAtLoad: clock_qnt.budget.toInt(),
    );
  }

  _ExpirySignal _expiry = _ExpirySignal();

  RunClock _newClock(bool countLoading, _ExpirySignal expiry) {
    final clock = RunClock(
      RunClockOptions(
        timeoutMs: clock_qnt.budget.toDouble(),
        stallMs: clock_qnt.stallBudget.toDouble(),
        countLoading: countLoading,
        files: clock_qnt.fileCount.toInt(),
        loadTimeoutMs: clock_qnt.loadLimit.toInt(),
      ),
      nowMicros: () => async.elapsed.inMicroseconds,
    );
    _previousClock = clock;
    clock.expired.then((_) => expiry.value = true);
    return clock;
  }

  @override
  clock_qnt.RunClockEvent decodeEvent(mbt.RecordedAction action) =>
      const clock_mbt.RunClockReplayDriver().decodeEvent(action);

  @override
  mbt.ReplayResult<_ProductionRunClockState> apply(
    _ProductionRunClockState previous,
    clock_qnt.RunClockEvent event,
  ) {
    final transition = const clock_qnt.RunClockMachine().reduce(
      previous.model,
      event,
    );
    if (transition case clock_qnt.Rejected()) {
      return const mbt.ReplayRejected();
    }
    final nextModel = (transition as clock_qnt.Applied).state;
    var clock = previous.clock;
    var expiry = previous.expiry;
    final activeFiles = <String>{...previous.activeFiles};
    var endedFiles = previous.endedFiles;
    var nextFile = previous.nextFile;
    var loadStartedAtMs = previous.loadStartedAtMs;
    var budgetAtLoad = previous.budgetAtLoad;

    switch (event) {
      case clock_qnt.Configure(:final flag):
        clock?.stop();
        _expiry = _ExpirySignal();
        expiry = _expiry;
        clock = _newClock(flag, _expiry);
        loadStartedAtMs = async.elapsed.inMilliseconds;
        budgetAtLoad = clock_qnt.budget.toInt();
      case clock_qnt.LoadFile():
        final file = 'mbt-${nextFile++}.dart';
        clock!.loaded(file);
        activeFiles.add(file);
      case clock_qnt.FinishFile():
        final file = activeFiles.first;
        clock!.finished(file);
        activeFiles.remove(file);
        endedFiles++;
      case clock_qnt.Progress():
        clock!.progress();
      case clock_qnt.TickLoading() || clock_qnt.TickExecuting():
        async.elapse(const Duration(milliseconds: 1));
        async.flushMicrotasks();
    }

    final loading =
        activeFiles.isEmpty && endedFiles < clock_qnt.fileCount.toInt();
    if (loading && loadStartedAtMs == null) {
      loadStartedAtMs = async.elapsed.inMilliseconds;
      budgetAtLoad = clock!.observation.remainingMs.round();
    } else if (!loading) {
      loadStartedAtMs = null;
    }

    return mbt.ReplayApplied(
      _ProductionRunClockState(
        model: nextModel,
        clock: clock,
        expiry: expiry,
        activeFiles: activeFiles,
        endedFiles: endedFiles,
        nextFile: nextFile,
        loadStartedAtMs: loadStartedAtMs,
        budgetAtLoad: budgetAtLoad,
      ),
    );
  }

  @override
  Map<String, mbt.ItfValue> snapshot(_ProductionRunClockState actual) => {
    'countLoading': mbt.ItfBool(actual.clock!.observation.countLoading),
    'loading': mbt.ItfBool(
      actual.clock!.observation.activeFiles == 0 &&
          actual.clock!.observation.endedFiles < clock_qnt.fileCount.toInt(),
    ),
    'activeFiles': mbt.ItfInt(
      BigInt.from(actual.clock!.observation.activeFiles),
    ),
    'endedFiles': mbt.ItfInt(BigInt.from(actual.clock!.observation.endedFiles)),
    'remaining': mbt.ItfInt(
      BigInt.from(actual.clock!.observation.remainingMs.round()),
    ),
    'stallRemaining': mbt.ItfInt(
      BigInt.from(actual.clock!.observation.stallRemainingMs.round()),
    ),
    'loadTicks': mbt.ItfInt(
      BigInt.from(
        actual.loadStartedAtMs == null
            ? 0
            : async.elapsed.inMilliseconds - actual.loadStartedAtMs!,
      ),
    ),
    'budgetAtLoad': mbt.ItfInt(BigInt.from(actual.budgetAtLoad)),
    'expired': mbt.ItfBool(actual.expiry.value),
    'expiryCount': mbt.ItfInt(actual.expiry.value ? BigInt.one : BigInt.zero),
  };

  void close() => _previousClock?.stop();
}

final class _SavedVerdict {
  const _SavedVerdict(this.status);

  final String status;
}

final class _CacheReplayState {
  const _CacheReplayState({required this.model});

  final cache_qnt.IncrementalCacheState model;
}

final class _ProductionIncrementalCacheDriver
    implements
        mbt.ReplayDriver<_CacheReplayState, cache_qnt.IncrementalCacheEvent> {
  _ProductionIncrementalCacheDriver(this.open)
    : _directory = Directory.systemTemp.createTempSync('mutator-cache-mbt-') {
    _checkpointPath = p.join(_directory.path, 'resume.jsonl');
    _snapshotPath = p.join(_directory.path, 'snapshot.json');
    _latestPath = p.join(_directory.path, 'latest.json');
  }

  final Directory _directory;
  late String _checkpointPath;
  late String _snapshotPath;
  late String _latestPath;
  final CheckpointStore Function(String, String) open;
  CheckpointStore? _checkpoint;
  String _input = 'v1';
  final _promoted = <String>{};
  bool _awaitingFinish = false;
  late Tally _tally;
  CliSnapshot? _temporary;
  CliSnapshot? _published;
  bool _crashed = false;
  bool _resumed = false;

  @override
  String get modelName => 'incremental_cache';

  @override
  Set<String> get stateKeys => const {
    'inputVersion',
    'promoted1',
    'promoted2',
    'awaitingFinish',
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
  _CacheReplayState initial() {
    _checkpoint?.close();
    for (final path in <String>[_checkpointPath, _snapshotPath, _latestPath]) {
      final file = File(path);
      if (file.existsSync()) file.deleteSync();
    }
    _input = 'v1';
    _promoted.clear();
    _awaitingFinish = false;
    _tally = _newTally();
    _temporary = null;
    _published = null;
    _crashed = false;
    _resumed = false;
    _checkpoint = open(_checkpointPath, _input);
    return _CacheReplayState(
      model: const cache_qnt.IncrementalCacheMachine().initial(),
    );
  }

  @override
  cache_qnt.IncrementalCacheEvent decodeEvent(mbt.RecordedAction action) =>
      const cache_mbt.IncrementalCacheReplayDriver().decodeEvent(action);

  @override
  mbt.ReplayResult<_CacheReplayState> apply(
    _CacheReplayState previous,
    cache_qnt.IncrementalCacheEvent event,
  ) {
    final transition = const cache_qnt.IncrementalCacheMachine().reduce(
      previous.model,
      event,
    );
    if (transition case cache_qnt.Rejected()) {
      return const mbt.ReplayRejected();
    }
    final next = (transition as cache_qnt.Applied).state;

    switch (event) {
      case cache_qnt.RunKey(:final key):
        // The trace abstracts test execution as a verdict; production Tally
        // receives that verdict before the checkpoint path is exercised.
        _runKey(key);
      case cache_qnt.Save(:final key):
        final index = key == 'k1' ? 0 : 1;
        final status = _tally.report[index]!.status.wireName;
        _checkpoint!.save(_jobs[index], _outcome(status));
        _promoted.add(key);
      case cache_qnt.ChangeInput(:final version):
        _promoted.clear();
        _awaitingFinish = false;
        _checkpoint?.close();
        _input = version;
        _checkpoint = open(_checkpointPath, _input);
        _tally = _newTally();
        _temporary = null;
        _crashed = false;
        _resumed = false;
      case cache_qnt.Crash():
        _promoted.clear();
        _awaitingFinish = false;
        _checkpoint?.close();
        _checkpoint = null;
        _tally = _newTally();
        _temporary = null;
        _crashed = true;
        _resumed = false;
      case cache_qnt.Resume():
        _checkpoint ??= open(_checkpointPath, _input);
        _tally = _newTally();
        _checkpoint!.restore(_jobs, _tally, killMatrix: false);
        _expectRestored(next, _tally);
        for (final job in _jobs) {
          if (_tally.report[job.index]!.source == 'reuse') {
            _promoted.add(job.entry.mutant.key);
          }
        }
        _crashed = false;
        _resumed = true;
      case cache_qnt.BuildTemporary():
        _temporary = _snapshotFor();
      case cache_qnt.Finish():
        _checkpoint!.finish();
        _promoted.clear();
        _awaitingFinish = false;
      case cache_qnt.Publish():
        _awaitingFinish = true;
        final snapshot = _temporary;
        if (snapshot == null) {
          throw StateError(
            'Quint published without a built production snapshot.',
          );
        }
        writeSnapshot(_snapshotPath, snapshot, _directory.path);
        publishSnapshot(_snapshotPath, _latestPath);
        _published = readSnapshot(_latestPath, _directory.path);
        if (_published == null) {
          throw StateError(
            'Published production snapshot could not be read back.',
          );
        }
    }

    return mbt.ReplayApplied(_CacheReplayState(model: next));
  }

  @override
  Map<String, mbt.ItfValue> snapshot(_CacheReplayState actual) {
    final publishedResults = {
      for (final result in _published?.results ?? const <MutantResult>[])
        result.key: result.status.wireName,
    };
    final result1 = _tally.report[0]!;
    final result2 = _tally.report[1]!;
    final temporaryResults = {
      for (final result in _temporary?.results ?? const <MutantResult>[])
        result.key: result.status.wireName,
    };
    return {
      'inputVersion': mbt.ItfString(_input),
      'promoted1': mbt.ItfBool(_promoted.contains('k1')),
      'promoted2': mbt.ItfBool(_promoted.contains('k2')),
      'awaitingFinish': mbt.ItfBool(_awaitingFinish),
      'stored1v1': mbt.ItfString(_stored('k1', 'v1')?.status ?? 'None'),
      'stored1v2': mbt.ItfString(_stored('k1', 'v2')?.status ?? 'None'),
      'stored2v1': mbt.ItfString(_stored('k2', 'v1')?.status ?? 'None'),
      'stored2v2': mbt.ItfString(_stored('k2', 'v2')?.status ?? 'None'),
      'result1': mbt.ItfString(_resultStatus(result1)),
      'result2': mbt.ItfString(_resultStatus(result2)),
      'reused1': mbt.ItfBool(result1.source == 'reuse'),
      'reused2': mbt.ItfBool(result2.source == 'reuse'),
      'temporary1': mbt.ItfString(temporaryResults['k1'] ?? 'None'),
      'temporary2': mbt.ItfString(temporaryResults['k2'] ?? 'None'),
      'snapshot1': mbt.ItfString(publishedResults['k1'] ?? 'None'),
      'snapshot2': mbt.ItfString(publishedResults['k2'] ?? 'None'),
      'snapshotInput': mbt.ItfString(_published?.envHash ?? 'None'),
      'crashed': mbt.ItfBool(_crashed),
      'resumed': mbt.ItfBool(_resumed),
    };
  }

  _SavedVerdict? _stored(String key, String version) {
    final checkpoint = open(_checkpointPath, version);
    final tally = _newTally();
    try {
      checkpoint.restore(_jobs, tally, killMatrix: false);
    } finally {
      checkpoint.close();
    }
    final index = key == 'k1' ? 0 : 1;
    final entry = tally.report[index]!;
    if (entry.source != 'reuse') return null;
    return _SavedVerdict(entry.status.wireName);
  }

  String _resultStatus(TallyEntry entry) =>
      entry.status == MutantStatus.pending ? 'None' : entry.status.wireName;

  void _runKey(String key) {
    final index = key == 'k1' ? 0 : 1;
    final status = _expectedFor(_input, key);
    _tally.settle(
      index,
      TallyEntry(
        mutant: _jobs[index].entry.mutant,
        status: MutantStatus.fromJson(status),
        source: 'run',
        killedBy: const [],
        coveredBy: const [],
      ),
    );
  }

  String _expectedFor(String input, String key) => input == 'v1'
      ? (key == 'k1' ? 'Survived' : 'Killed')
      : (key == 'k1' ? 'Killed' : 'Survived');

  void _expectRestored(cache_qnt.IncrementalCacheState expected, Tally tally) {
    for (var index = 0; index < _jobs.length; index++) {
      final entry = tally.report[index]!;
      final result = index == 0 ? expected.result1 : expected.result2;
      final reused = index == 0 ? expected.reused1 : expected.reused2;
      expect(
        reused ? entry.status.wireName : 'None',
        result,
        reason:
            'Checkpoint restore status for ${_jobs[index].entry.mutant.key}',
      );
      expect(
        entry.source == 'reuse',
        reused,
        reason:
            'Checkpoint restore for ${_jobs[index].entry.mutant.key} at input ${expected.inputVersion}; result $result, actual source ${entry.source}',
      );
    }
  }

  CliSnapshot _snapshotFor() => CliSnapshot(
    toolVersion: 'mbt',
    envHash: _input,
    results: [
      _mutantResult('k1', _resultStatus(_tally.report[0]!)),
      _mutantResult('k2', _resultStatus(_tally.report[1]!)),
    ],
    tests: const [],
  );

  MutantResult _mutantResult(String key, String status) => MutantResult(
    key: key,
    file: p.join(_directory.path, 'lib', '$key.dart'),
    scopeId: 'scope-$key',
    scopeHash: 'scope-hash-$key',
    status: MutantStatus.fromJson(status),
    killedBy: const [],
    coveredBy: const [],
  );

  MutantRunResult _outcome(String status) => MutantRunResult(
    status: MutantStatus.fromJson(status),
    killedBy: const [],
    durationMs: 1,
  );

  Tally _newTally() {
    final tally = Tally();
    for (var index = 0; index < _jobs.length; index++) {
      final mutant = _jobs[index].entry.mutant;
      tally.hold(
        index,
        TallyEntry(
          mutant: mutant,
          status: MutantStatus.pending,
          source: 'run',
          killedBy: const [],
          coveredBy: const [],
        ),
      );
    }
    return tally;
  }

  late final List<Job> _jobs = [_cacheJob(0, 'k1'), _cacheJob(1, 'k2')];

  Job _cacheJob(int index, String key) {
    final start = Position(line: 1, column: 0);
    final end = Position(line: 1, column: 1);
    final mutant = Mutant(
      key: key,
      file: 'lib/$key.dart',
      mutator: 'BooleanLiteral',
      range: const Range(start: 0, end: 1),
      location: Location(start: start, end: end),
      original: 'true',
      replacement: 'false',
      scope: Scope(
        id: 'scope-$key',
        hash: 'scope-hash-$key',
        range: const Range(start: 0, end: 1),
        location: Location(start: start, end: end),
      ),
    );
    return Job(
      index: index,
      entry: RunPlanEntry(
        mutant: mutant,
        tests: const [],
        isStatic: false,
        timeoutMs: 1,
      ),
    );
  }

  void close() {
    _checkpoint?.close();
    _directory.deleteSync(recursive: true);
  }
}

final class _SchedulerJob implements ShardedJob {
  const _SchedulerJob(this.id);

  final String id;

  @override
  List<List<String>> get shards => [
    ['$id-s1'],
    ['$id-s2'],
  ];
}

final class _ScheduledShard {
  _ScheduledShard(this.job, this.shardIndex);

  final String job;
  final int shardIndex;
  final Completer<void> start = Completer<void>();
  final Completer<MutantRunResult> result = Completer<MutantRunResult>();
  bool active = false;
  String? outcome;
}

final class _SchedulerHarness {
  _SchedulerHarness(
    this.async,
    this.allShards, {
    bool initiallyStopped = false,
  }) {
    deadline = initiallyStopped;
    _run = runSharded<_SchedulerJob>(
      workers: 2,
      jobs: const [_SchedulerJob('j1'), _SchedulerJob('j2')],
      allShards: allShards,
      shouldStop: () => deadline,
      precheck: (job) async {
        if (job.id == 'j1') {
          await precheck1Start.future;
          phase1 = 'checking';
          precheck1Entered = true;
          return await precheck1.future;
        }
        await precheck2Start.future;
        precheck2Entered = true;
        return await precheck2.future;
      },
      run: (worker, job, shard) async {
        final shardIndex = shard.single.endsWith('-s1') ? 0 : 1;
        final request = _ScheduledShard(job.id, shardIndex);
        scheduled.add(request);
        await request.start.future;
        request.active = true;
        final bit = 1 << shardIndex;
        if (job.id == 'j1') {
          phase1 = 'running';
          started1 |= bit;
          inFlight1 |= bit;
        } else {
          phase2 = 'running';
          started2 |= bit;
          inFlight2 |= bit;
        }
        final result = await request.result.future;
        request.active = false;
        if (job.id == 'j1') {
          inFlight1 &= ~bit;
          seen1 |= bit;
        } else {
          inFlight2 &= ~bit;
          seen2 |= bit;
        }
        return result;
      },
      onDone: (job, outcome) {
        doneCount[job.id] = (doneCount[job.id] ?? 0) + 1;
        outcomes[job.id] = outcome;
        if (job.id == 'j1') {
          phase1 = 'settled';
          settled1 = true;
          settleCount1++;
        } else {
          phase2 = 'settled';
          settled2 = true;
          settleCount2++;
        }
      },
    );
    async.flushMicrotasks();
  }

  final FakeAsync async;
  final bool allShards;
  final Completer<void> precheck1Start = Completer<void>();
  final Completer<void> precheck2Start = Completer<void>();
  final Completer<bool> precheck1 = Completer<bool>();
  final Completer<bool> precheck2 = Completer<bool>();
  final List<_ScheduledShard> scheduled = [];
  final Map<String, MutantRunResult> outcomes = {};
  final Map<String, int> doneCount = {};
  late final Future<List<_SchedulerJob>> _run;
  bool precheck1Entered = false;
  bool precheck2Entered = false;
  bool deadline = false;
  bool settled1 = false;
  bool settled2 = false;
  int settleCount1 = 0;
  int settleCount2 = 0;
  String phase1 = 'pending';
  String phase2 = 'pending';
  int started1 = 0;
  int started2 = 0;
  int inFlight1 = 0;
  int inFlight2 = 0;
  int seen1 = 0;
  int seen2 = 0;
  int flightAtDeadline1 = 0;
  int flightAtDeadline2 = 0;

  void beginPrecheck() {
    if (!precheck1Start.isCompleted) precheck1Start.complete();
    async.flushMicrotasks();
  }

  void finishPrecheck(bool skip) {
    if (!precheck1.isCompleted) precheck1.complete(skip);
    if (skip) {
      phase1 = 'settled';
      settled1 = true;
      settleCount1++;
      outcomes['j1'] = MutantRunResult(
        status: MutantStatus.survived,
        killedBy: const [],
        durationMs: 0,
        reason: 'Precheck',
      );
    } else {
      phase1 = 'ready';
    }
    async.flushMicrotasks();
  }

  void readyJob2() {
    if (!precheck2Start.isCompleted) precheck2Start.complete();
    async.flushMicrotasks();
    if (!precheck2.isCompleted) precheck2.complete(false);
    if (phase2 == 'pending') phase2 = 'ready';
    async.flushMicrotasks();
  }

  void startShard(String job, int shardIndex) {
    final request = scheduled.firstWhere(
      (item) =>
          item.job == job &&
          item.shardIndex == shardIndex &&
          !item.start.isCompleted,
      orElse: () => throw StateError(
        'runSharded did not schedule $job shard $shardIndex before its Quint startShard event. Scheduled: ${scheduled.map((item) => '${item.job}:${item.shardIndex}(start=${item.start.isCompleted}, active=${item.active}, result=${item.result.isCompleted})').join(', ')}',
      ),
    );
    request.start.complete();
    async.flushMicrotasks();
  }

  void completeShard(String job, int shardIndex, String outcome) {
    final request = scheduled.firstWhere(
      (item) =>
          item.job == job &&
          item.shardIndex == shardIndex &&
          item.active &&
          !item.result.isCompleted,
      orElse: () => throw StateError(
        'No active production shard for $job shard $shardIndex.',
      ),
    );
    request.result.complete(
      MutantRunResult(
        status: MutantStatus.fromJson(outcome),
        killedBy: const [],
        durationMs: 1,
      ),
    );
    request.outcome = outcome;
    async.flushMicrotasks();
  }

  void stopAtDeadline() {
    deadline = true;
    flightAtDeadline1 = inFlight1;
    flightAtDeadline2 = inFlight2;
  }

  void close() {
    deadline = true;
    if (!precheck1.isCompleted) precheck1.complete(false);
    if (!precheck2.isCompleted) precheck2.complete(false);
    for (final request in scheduled) {
      if (!request.start.isCompleted) request.start.complete();
      if (!request.result.isCompleted) {
        request.result.complete(
          MutantRunResult(
            status: MutantStatus.survived,
            killedBy: const [],
            durationMs: 0,
          ),
        );
      }
    }
    async.flushMicrotasks();
    unawaited(_run);
  }
}

final class _ProductionShardedSchedulerState {
  const _ProductionShardedSchedulerState({
    required this.model,
    required this.harness,
    required this.allShards,
  });

  final scheduler_qnt.ShardedSchedulerState model;
  final _SchedulerHarness? harness;
  final bool allShards;
}

final class _ProductionShardedSchedulerDriver
    implements
        mbt.ReplayDriver<
          _ProductionShardedSchedulerState,
          scheduler_qnt.ShardedSchedulerEvent
        > {
  _ProductionShardedSchedulerDriver(this.async);

  final FakeAsync async;
  _SchedulerHarness? _previousHarness;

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
  _ProductionShardedSchedulerState initial() {
    _previousHarness?.close();
    return _ProductionShardedSchedulerState(
      model: const scheduler_qnt.ShardedSchedulerMachine().initial(),
      harness: null,
      allShards: true,
    );
  }

  @override
  scheduler_qnt.ShardedSchedulerEvent decodeEvent(mbt.RecordedAction action) =>
      const scheduler_mbt.ShardedSchedulerReplayDriver().decodeEvent(action);

  @override
  mbt.ReplayResult<_ProductionShardedSchedulerState> apply(
    _ProductionShardedSchedulerState previous,
    scheduler_qnt.ShardedSchedulerEvent event,
  ) {
    final transition = const scheduler_qnt.ShardedSchedulerMachine().reduce(
      previous.model,
      event,
    );
    if (transition case scheduler_qnt.Rejected()) {
      return const mbt.ReplayRejected();
    }
    final nextModel = (transition as scheduler_qnt.Applied).state;
    var allShards = previous.allShards;
    if (event case scheduler_qnt.Configure(:final flag)) {
      allShards = flag;
    }
    var harness = previous.harness;
    if (event is! scheduler_qnt.Configure) {
      harness ??= _SchedulerHarness(async, allShards);
      _previousHarness = harness;
    }
    switch (event) {
      case scheduler_qnt.Configure():
        break;
      case scheduler_qnt.BeginPrecheck():
        final currentHarness = harness!;
        currentHarness.beginPrecheck();
        if (!currentHarness.precheck1Entered) {
          throw StateError(
            'Production runSharded did not enter precheck for j1.',
          );
        }
      case scheduler_qnt.FinishPrecheck(:final skip):
        harness!.finishPrecheck(skip);
      case scheduler_qnt.ReadyWithoutPrecheck():
        final currentHarness = harness!;
        currentHarness.readyJob2();
        if (!currentHarness.precheck2Entered) {
          throw StateError('Production runSharded did not precheck j2.');
        }
      case scheduler_qnt.StartShard(:final job, :final shardIndex):
        harness!.startShard(job, shardIndex.toInt());
      case scheduler_qnt.CompleteShard(
        :final job,
        :final shardIndex,
        :final outcome,
      ):
        harness!.completeShard(job, shardIndex.toInt(), outcome);
      case scheduler_qnt.StopAtDeadline():
        harness ??= _SchedulerHarness(async, allShards, initiallyStopped: true);
        _previousHarness = harness;
        harness.stopAtDeadline();
    }
    _assertProductionSchedulerState(nextModel, harness);
    return mbt.ReplayApplied(
      _ProductionShardedSchedulerState(
        model: nextModel,
        harness: harness,
        allShards: allShards,
      ),
    );
  }

  void _assertProductionSchedulerState(
    scheduler_qnt.ShardedSchedulerState expected,
    _SchedulerHarness? actual,
  ) {
    if (actual == null) return;
    expect(
      actual.started1,
      expected.started1.toInt(),
      reason: 'j1 started shards',
    );
    expect(
      actual.started2,
      expected.started2.toInt(),
      reason: 'j2 started shards',
    );
    expect(
      actual.inFlight1,
      expected.inFlight1.toInt(),
      reason: 'j1 in-flight shards',
    );
    expect(
      actual.inFlight2,
      expected.inFlight2.toInt(),
      reason: 'j2 in-flight shards',
    );
    expect(
      actual.settleCount1,
      expected.settleCount1.toInt(),
      reason: 'j1 settlements',
    );
    expect(
      actual.settleCount2,
      expected.settleCount2.toInt(),
      reason: 'j2 settlements',
    );
    expect(actual.doneCount.values.every((count) => count <= 1), isTrue);
    if (expected.settled1 && expected.verdict1 != 'Precheck') {
      expect(actual.outcomes['j1']?.status.wireName, expected.verdict1);
    }
    if (expected.settled2 && expected.verdict2 != 'Precheck') {
      expect(actual.outcomes['j2']?.status.wireName, expected.verdict2);
    }
  }

  @override
  Map<String, mbt.ItfValue> snapshot(
    _ProductionShardedSchedulerState actual,
  ) => {
    'allShards': mbt.ItfBool(actual.allShards),
    'phase1': mbt.ItfString(actual.harness?.phase1 ?? 'pending'),
    'phase2': mbt.ItfString(actual.harness?.phase2 ?? 'pending'),
    'nextShard1': mbt.ItfInt(
      BigInt.from(_startedCount(actual.harness?.started1 ?? 0)),
    ),
    'nextShard2': mbt.ItfInt(
      BigInt.from(_startedCount(actual.harness?.started2 ?? 0)),
    ),
    'started1': mbt.ItfInt(BigInt.from(actual.harness?.started1 ?? 0)),
    'started2': mbt.ItfInt(BigInt.from(actual.harness?.started2 ?? 0)),
    'inFlight1': mbt.ItfInt(BigInt.from(actual.harness?.inFlight1 ?? 0)),
    'inFlight2': mbt.ItfInt(BigInt.from(actual.harness?.inFlight2 ?? 0)),
    'seen1': mbt.ItfInt(BigInt.from(actual.harness?.seen1 ?? 0)),
    'seen2': mbt.ItfInt(BigInt.from(actual.harness?.seen2 ?? 0)),
    'verdict1': mbt.ItfString(_verdict(actual.harness, 'j1')),
    'verdict2': mbt.ItfString(_verdict(actual.harness, 'j2')),
    'settled1': mbt.ItfBool(actual.harness?.settled1 ?? false),
    'settled2': mbt.ItfBool(actual.harness?.settled2 ?? false),
    'settleCount1': mbt.ItfInt(BigInt.from(actual.harness?.settleCount1 ?? 0)),
    'settleCount2': mbt.ItfInt(BigInt.from(actual.harness?.settleCount2 ?? 0)),
    'deadline': mbt.ItfBool(actual.harness?.deadline ?? false),
    'flightAtDeadline1': mbt.ItfInt(
      BigInt.from(actual.harness?.flightAtDeadline1 ?? 0),
    ),
    'flightAtDeadline2': mbt.ItfInt(
      BigInt.from(actual.harness?.flightAtDeadline2 ?? 0),
    ),
  };

  int _startedCount(int mask) => (mask & 1) + ((mask >> 1) & 1);

  String _verdict(_SchedulerHarness? harness, String job) {
    final outcome = harness?.outcomes[job];
    if (outcome?.reason == 'Precheck') return 'Precheck';
    final observed =
        harness?.scheduled
            .where((request) => request.job == job && request.outcome != null)
            .map((request) => request.outcome!)
            .toList() ??
        const <String>[];
    if (observed.isEmpty) return outcome?.status.wireName ?? 'None';
    if (outcome != null) return outcome.status.wireName;
    if (harness?.allShards != true) {
      return observed.firstWhere(
        (status) => status != 'Survived',
        orElse: () => 'Survived',
      );
    }
    if (observed.contains('Killed')) return 'Killed';
    if (observed.contains('RuntimeError')) return 'RuntimeError';
    return 'Survived';
  }

  void close() => _previousHarness?.close();
}
