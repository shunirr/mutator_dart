import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/runner/process_guard.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

final class _FakeWin32JobApi implements Win32JobApi {
  _FakeWin32JobApi({
    this.jobHandle = 10,
    this.processHandle = 20,
    this.assignSuccess = true,
  });

  final int jobHandle;
  final int processHandle;
  final bool assignSuccess;

  int terminateCount = 0;
  final List<int> closedHandles = <int>[];

  @override
  int createJob() => jobHandle;

  @override
  int openProcess(int pid) => processHandle;

  @override
  bool assignProcess(int jobHandle, int processHandle) => assignSuccess;

  @override
  void terminateJob(int jobHandle, int exitCode) {
    terminateCount++;
  }

  @override
  void closeHandle(int handle) {
    closedHandles.add(handle);
  }
}

void main() {
  test(
    'parseProcessTable parses POSIX ps lines and ignores malformed ones',
    () {
      const raw = '''
  101     1 Thu Dec 28 10:00:00 2026
  202   101 Thu Dec 28 10:00:05 2026
bad line
  303   202   Thu Dec 28 10:01:00 2026  

''';
      final table = parseProcessTable(raw);
      expect(table, const <ProcessInfo>[
        ProcessInfo(pid: 101, ppid: 1, start: 'Thu Dec 28 10:00:00 2026'),
        ProcessInfo(pid: 202, ppid: 101, start: 'Thu Dec 28 10:00:05 2026'),
        ProcessInfo(pid: 303, ppid: 202, start: 'Thu Dec 28 10:01:00 2026'),
      ]);
    },
  );

  test('orphansToKill selects only ppid==1 workers of gone CLI with matching start', () {
    const table = <ProcessInfo>[
      // CLI 100 is still alive with matching start
      ProcessInfo(pid: 100, ppid: 50, start: 'T1'),
      ProcessInfo(pid: 101, ppid: 1, start: 'T1'),
      // CLI 200 is gone; 201 is orphan (ppid=1, matching start);
      // 202 is reused PID (different start); 203 is not orphan (ppid=99)
      ProcessInfo(pid: 201, ppid: 1, start: 'T2'),
      ProcessInfo(pid: 202, ppid: 1, start: 'T_OTHER'),
      ProcessInfo(pid: 203, ppid: 99, start: 'T2'),
      // CLI 300 had PID reused with different start; 301 is orphan
      ProcessInfo(pid: 300, ppid: 50, start: 'NEW_CLI'),
      ProcessInfo(pid: 301, ppid: 1, start: 'T3'),
    ];

    final records = <RunRecord>[
      RunRecord(
        cli: const ProcessInfo(pid: 100, ppid: 50, start: 'T1'),
        workers: const <ProcessInfo>[
          ProcessInfo(pid: 101, ppid: 100, start: 'T1'),
        ],
      ),
      RunRecord(
        cli: const ProcessInfo(pid: 200, ppid: 50, start: 'T2'),
        workers: const <ProcessInfo>[
          ProcessInfo(pid: 201, ppid: 200, start: 'T2'),
          ProcessInfo(pid: 202, ppid: 200, start: 'T2'),
          ProcessInfo(pid: 203, ppid: 200, start: 'T2'),
          ProcessInfo(pid: 999, ppid: 200, start: 'T2'),
        ],
      ),
      RunRecord(
        cli: const ProcessInfo(pid: 300, ppid: 50, start: 'T3'),
        workers: const <ProcessInfo>[
          ProcessInfo(pid: 301, ppid: 300, start: 'T3'),
        ],
      ),
    ];

    expect(orphansToKill(records, table), equals(<int>[201, 301]));
  });

  test('descendantsIn finds transitive children and prevents cycles', () {
    const table = <ProcessInfo>[
      ProcessInfo(pid: 10, ppid: 1, start: 'A'),
      ProcessInfo(pid: 20, ppid: 10, start: 'B'),
      ProcessInfo(pid: 30, ppid: 10, start: 'C'),
      ProcessInfo(pid: 40, ppid: 20, start: 'D'),
      ProcessInfo(pid: 50, ppid: 40, start: 'E'),
      // Cycle back to 20: must not loop infinitely
      ProcessInfo(pid: 20, ppid: 50, start: 'B'),
      // Unrelated branch
      ProcessInfo(pid: 99, ppid: 1, start: 'Z'),
    ];
    final found = descendantsIn(table, 10);
    expect(
      found.map((ProcessInfo p) => p.pid),
      unorderedEquals(<int>[20, 30, 40, 50]),
    );
    expect(descendantsIn(table, 999), isEmpty);
  });

  test(
    'writeRecord, readRecords, and reapOrphans manage .mutator/processes',
    () async {
      final tmp = await Directory.systemTemp.createTemp('mutator_proc_rec_');
      addTearDown(() async {
        if (tmp.existsSync()) {
          await tmp.delete(recursive: true);
        }
      });
      final nestedDir = p.join(tmp.path, 'nested', 'mutator');
      expect(readRecords(nestedDir), isEmpty);
      expect(reapOrphans(nestedDir), 0);

      final table = processTable();
      expect(table, isNotEmpty);
      final selfInfo = table.firstWhere(
        (ProcessInfo entry) => entry.pid == pid,
      );

      // Creates nested parent directories recursively and persists record.
      writeRecord(
        nestedDir,
        RunRecord(cli: selfInfo, workers: const <ProcessInfo>[]),
      );
      writeRecord(
        nestedDir,
        RunRecord(
          cli: const ProcessInfo(pid: 999999, ppid: 1, start: 'GONE'),
          workers: const <ProcessInfo>[
            ProcessInfo(pid: 999998, ppid: 1, start: 'GONE'),
          ],
        ),
      );
      File(p.join(nestedDir, 'processes', 'corrupt.json'))
          .writeAsStringSync('{');
      File(p.join(nestedDir, 'processes', 'ignore.txt')).writeAsStringSync('x');
      Directory(p.join(nestedDir, 'processes', 'subdir.json')).createSync();

      final loaded = readRecords(nestedDir);
      expect(loaded.length, 2);
      expect(reapOrphans(nestedDir), 0);
      final remaining = readRecords(nestedDir);
      expect(remaining.length, 1);
      expect(remaining.single.record.cli, selfInfo);
    },
  );

  test('GuardedProcess kills entire process tree including detached subshell children', () async {
    if (Platform.isWindows) {
      return;
    }
    final tmp = await Directory.systemTemp.createTemp('mutator_guard_tree_');
    addTearDown(() async {
      if (tmp.existsSync()) {
        await tmp.delete(recursive: true);
      }
    });
    final childPidFile = p.join(tmp.path, 'child.pid');
    final registry = <GuardedProcess>{};
    final guarded = await GuardedProcess.start('sh', <String>[
      '-c',
      '(sleep 30 >/dev/null 2>&1 & echo \$! > "$childPidFile"); sleep 30',
    ], registry: registry);
    expect(registry, contains(guarded));
    expect(guarded.usesProcessGroup, isTrue);

    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (!File(childPidFile).existsSync() &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    expect(File(childPidFile).existsSync(), isTrue);
    final grandchildPid = int.parse(
      File(childPidFile).readAsStringSync().trim(),
    );

    expect(guarded.isClosed, isFalse);
    guarded.killTree();
    expect(guarded.isClosed, isTrue);
    // Second killTree() is an idempotent no-op.
    guarded.killTree();
    expect(registry, isNot(contains(guarded)));
    await guarded.process.exitCode;
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final probe = Process.runSync('kill', <String>['-0', '$grandchildPid']);
    expect(probe.exitCode, isNot(0));

    final shortProc = await GuardedProcess.start('sh', const <String>[
      '-c',
      'exit 0',
    ], registry: registry);
    await shortProc.process.exitCode;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(shortProc.isClosed, isTrue);
    expect(registry, isNot(contains(shortProc)));
  });

  test('parent exit releases inherited pipes and the process group', () async {
    if (Platform.isWindows) return;
    final registry = <GuardedProcess>{};
    final guarded = await GuardedProcess.start('sh', [
      '-c',
      r'sleep 30 & echo $!',
    ], registry: registry);
    final output = guarded.process.stdout.transform(utf8.decoder).join();
    final errors = guarded.process.stderr.drain<void>();
    expect(await guarded.process.exitCode, 0);
    final pid = int.parse(
      (await output.timeout(const Duration(seconds: 4))).trim(),
    );
    await errors.timeout(const Duration(seconds: 4));
    expect(registry, isEmpty);
    final state = Process.runSync('ps', [
      '-o',
      'stat=',
      '-p',
      '$pid',
    ]).stdout.toString().trim();
    expect(state.isEmpty || state.startsWith('Z'), isTrue);
  });

  test('reapOrphans kills real reparented orphan worker on POSIX', () async {
    if (Platform.isWindows) {
      return;
    }
    final tmp = await Directory.systemTemp.createTemp('mutator_reap_real_');
    addTearDown(() async {
      if (tmp.existsSync()) {
        await tmp.delete(recursive: true);
      }
    });
    final orphanPidFile = p.join(tmp.path, 'orphan.pid');
    final launcher = await Process.run('sh', <String>[
      '-c',
      'sleep 30 >/dev/null 2>&1 & echo \$! > "$orphanPidFile"',
    ]);
    expect(launcher.exitCode, 0);
    final orphanPid = int.parse(File(orphanPidFile).readAsStringSync().trim());
    addTearDown(() => killAll(<int>[orphanPid]));

    var table = processTable();
    var orphanInfo = table.where((p0) => p0.pid == orphanPid).firstOrNull;
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (orphanInfo != null &&
        orphanInfo.ppid != 1 &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      table = processTable();
      orphanInfo = table.where((p0) => p0.pid == orphanPid).firstOrNull;
    }
    expect(orphanInfo, isNotNull);
    expect(orphanInfo!.ppid, 1);

    writeRecord(
      tmp.path,
      RunRecord(
        cli: const ProcessInfo(pid: 999991, ppid: 1, start: 'DEAD_CLI'),
        workers: <ProcessInfo>[orphanInfo],
      ),
    );

    final reaped = reapOrphans(tmp.path);
    expect(reaped, 1);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      Process.runSync('kill', <String>['-0', '$orphanPid']).exitCode,
      isNot(0),
    );
  });

  test(
    'recordProcesses tracks extraWorkerPids without duplicates and cleans up',
    () async {
      final tmp = await Directory.systemTemp.createTemp('mutator_rec_proc_');
      addTearDown(() async {
        if (tmp.existsSync()) {
          await tmp.delete(recursive: true);
        }
      });
      final table = processTable();
      final selfParent = table.firstWhere((e) => e.pid == pid).ppid;

      final stop = recordProcesses(
        tmp.path,
        interval: const Duration(seconds: 60),
        extraWorkerPids: () => <int>[selfParent, selfParent, 99999999],
      );
      final recordPath = p.join(tmp.path, 'processes', '$pid.json');
      expect(File(recordPath).existsSync(), isTrue);
      final parsed = RunRecord.fromJson(
        jsonDecode(File(recordPath).readAsStringSync()) as Map<String, Object?>,
      );
      expect(parsed.workers.where((w) => w.pid == selfParent).length, 1);
      stop();
      expect(File(recordPath).existsSync(), isFalse);
    },
  );

  test('ProcessInfo and RunRecord JSON round-trip and value equality', () {
    final rec = RunRecord(
      cli: const ProcessInfo(pid: 1, ppid: 0, start: 'S1'),
      workers: const <ProcessInfo>[ProcessInfo(pid: 2, ppid: 1, start: 'S2')],
    );
    final decoded = RunRecord.fromJson(rec.toJson());
    expect(decoded, rec);
    expect(decoded.hashCode, rec.hashCode);
    expect(decoded.cli.toString(), contains('pid: 1'));
    expect(
      rec,
      isNot(
        RunRecord(
          cli: const ProcessInfo(pid: 1, ppid: 0, start: 'S1'),
          workers: const <ProcessInfo>[],
        ),
      ),
    );
    expect(
      rec,
      isNot(
        RunRecord(
          cli: const ProcessInfo(pid: 1, ppid: 0, start: 'S1'),
          workers: const <ProcessInfo>[
            ProcessInfo(pid: 3, ppid: 1, start: 'S2'),
          ],
        ),
      ),
    );
  });

  test(
    'resolvePosixSetsidCommand covers perl, setsid, and direct fallback',
    () {
      final perl = resolvePosixSetsidCommand('dart', const <String>[
        'test',
      ], fileExists: (String path) => path == '/usr/bin/perl');
      expect(perl.executable, '/usr/bin/perl');
      expect(perl.usesProcessGroup, isTrue);

      final setsid = resolvePosixSetsidCommand('dart', const <String>[
        'test',
      ], fileExists: (String path) => path == '/usr/bin/setsid');
      expect(setsid.executable, '/usr/bin/setsid');
      expect(setsid.arguments, const <String>['dart', 'test']);
      expect(setsid.usesProcessGroup, isTrue);

      final direct = resolvePosixSetsidCommand('dart', const <String>[
        'test',
      ], fileExists: (_) => false);
      expect(direct.executable, 'dart');
      expect(direct.arguments, const <String>['test']);
      expect(direct.usesProcessGroup, isFalse);
    },
  );

  test('stopDescendantsOnTermination handles SIGINT 130, SIGTERM 143, and idempotency', () async {
    final sigint = StreamController<ProcessSignal>();
    final sigterm = StreamController<ProcessSignal>();
    final exitCodes = <int>[];
    var cleaned = 0;

    final proc = await GuardedProcess.start('sleep', const <String>['30']);
    addTearDown(proc.killTree);

    final killedPids = <int>[];
    final guard = stopDescendantsOnTermination(
      activeProcesses: <GuardedProcess>[proc],
      onBeforeExit: () => cleaned++,
      exitFn: exitCodes.add,
      killDescendantsFn: killedPids.add,
      sigintStream: sigint.stream,
      sigtermStream: sigterm.stream,
    );

    sigint.add(ProcessSignal.sigint);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    // Second signal must be ignored once handled == true.
    sigterm.add(ProcessSignal.sigterm);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(exitCodes, equals(<int>[130]));
    expect(cleaned, 1);
    expect(killedPids, equals(<int>[pid]));
    expect(proc.isClosed, isTrue);
    await guard.cancel();
    await sigint.close();
    await sigterm.close();

    // Also verify SIGTERM 143 path separately.
    final sigint2 = StreamController<ProcessSignal>();
    final sigterm2 = StreamController<ProcessSignal>();
    final exitCodes2 = <int>[];
    final guard2 = stopDescendantsOnTermination(
      exitFn: exitCodes2.add,
      killDescendantsFn: (_) {},
      sigintStream: sigint2.stream,
      sigtermStream: sigterm2.stream,
    );
    sigterm2.add(ProcessSignal.sigterm);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(exitCodes2, equals(<int>[143]));
    await guard2.cancel();
    await sigint2.close();
    await sigterm2.close();
  });

  test('WindowsJobObject attaches, terminates, closes idempotently, and handles failures', () {
    expect(
      WindowsJobObject.tryAttach(1, _FakeWin32JobApi(jobHandle: 0)),
      isNull,
    );
    final failedOpen = _FakeWin32JobApi(jobHandle: 11, processHandle: 0);
    expect(WindowsJobObject.tryAttach(1, failedOpen), isNull);
    expect(failedOpen.closedHandles, equals(<int>[11]));

    final failedAssign = _FakeWin32JobApi(
      jobHandle: 12,
      processHandle: 22,
      assignSuccess: false,
    );
    expect(WindowsJobObject.tryAttach(1, failedAssign), isNull);
    expect(failedAssign.closedHandles, equals(<int>[22, 12]));

    final okApi = _FakeWin32JobApi(jobHandle: 13, processHandle: 23);
    final job = WindowsJobObject.tryAttach(1, okApi)!;
    expect(okApi.closedHandles, equals(<int>[23]));
    job.terminateAndClose();
    job.terminateAndClose();
    job.close();
    expect(okApi.terminateCount, 1);
    expect(okApi.closedHandles, equals(<int>[23, 13]));

    final closeApi = _FakeWin32JobApi(jobHandle: 14, processHandle: 24);
    final job2 = WindowsJobObject.tryAttach(1, closeApi)!;
    job2.close();
    job2.close();
    expect(closeApi.closedHandles, equals(<int>[24, 14]));
  });

  property('kiri_check PBT: descendantsIn returns strict subset without duplicates or root', () {
    forAll(
      list(
        combine3(
          integer(min: 2, max: 30),
          integer(min: 1, max: 30),
          constant('T'),
        ),
        maxLength: 25,
      ),
      (List<(int, int, String)> raw) {
        final table = <ProcessInfo>[
          for (final item in raw)
            ProcessInfo(pid: item.$1, ppid: item.$2, start: item.$3),
        ];
        final found = descendantsIn(table, 1);
        final pids = found.map((ProcessInfo p) => p.pid).toList();
        expect(pids.toSet().length, pids.length);
        for (final pInfo in found) {
          expect(pInfo.pid, isNot(1));
        }
      },
    );
  });
}
