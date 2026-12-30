// Cross-platform process-tree termination, SIGINT/SIGTERM cleanup,
// `.mutator/processes/<pid>.json` recording, and orphan reaping.

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

/// Snapshot of a single OS process as reported by `ps`.
@immutable
final class ProcessInfo {
  const ProcessInfo({
    required this.pid,
    required this.ppid,
    required this.start,
  });

  factory ProcessInfo.fromJson(Map<String, Object?> json) => ProcessInfo(
    pid: (json['pid']! as num).toInt(),
    ppid: (json['ppid']! as num).toInt(),
    start: json['start']! as String,
  );

  final int pid;
  final int ppid;

  /// Process start timestamp (`lstart`) paired with [pid] to avoid PID reuse.
  final String start;

  Map<String, Object?> toJson() => <String, Object?>{
    'pid': pid,
    'ppid': ppid,
    'start': start,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ProcessInfo &&
          other.pid == pid &&
          other.ppid == ppid &&
          other.start == start;

  @override
  int get hashCode => Object.hash(pid, ppid, start);

  @override
  String toString() => 'ProcessInfo(pid: $pid, ppid: $ppid, start: $start)';
}

/// Active run record persisted under `.mutator/processes/<pid>.json`.
@immutable
final class RunRecord {
  RunRecord({required this.cli, required List<ProcessInfo> workers})
    : workers = List<ProcessInfo>.unmodifiable(workers);

  factory RunRecord.fromJson(Map<String, Object?> json) => RunRecord(
    cli: ProcessInfo.fromJson(json['cli']! as Map<String, Object?>),
    workers: (json['workers']! as List<Object?>)
        .map((Object? e) => ProcessInfo.fromJson(e! as Map<String, Object?>))
        .toList(),
  );

  final ProcessInfo cli;
  final List<ProcessInfo> workers;

  Map<String, Object?> toJson() => <String, Object?>{
    'cli': cli.toJson(),
    'workers': workers.map((ProcessInfo w) => w.toJson()).toList(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RunRecord &&
          other.cli == cli &&
          _listEquals(other.workers, workers);

  @override
  int get hashCode => Object.hash(cli, Object.hashAll(workers));
}

/// A parsed record file on disk paired with its file path.
@immutable
final class RecordedRun {
  const RecordedRun({required this.file, required this.record});

  final String file;
  final RunRecord record;
}

final RegExp _psLinePattern = RegExp(r'^\s*(\d+)\s+(\d+)\s+(.+?)\s*$');

/// Parses `ps -A -o pid=,ppid=,lstart=` stdout into [ProcessInfo] entries.
List<ProcessInfo> parseProcessTable(String rawOutput) {
  final result = <ProcessInfo>[];
  for (final line in rawOutput.split('\n')) {
    final match = _psLinePattern.firstMatch(line);
    if (match == null) {
      continue;
    }
    final pid = int.tryParse(match.group(1)!);
    final ppid = int.tryParse(match.group(2)!);
    final start = match.group(3)!.trim();
    if (pid == null || ppid == null || start.isEmpty) {
      continue;
    }
    result.add(ProcessInfo(pid: pid, ppid: ppid, start: start));
  }
  return result;
}

/// Every OS process with its parent and start time; empty on Windows or when
/// `ps` is unavailable.
List<ProcessInfo> processTable() {
  if (Platform.isWindows) {
    return const <ProcessInfo>[];
  }
  try {
    final env = <String, String>{...Platform.environment, 'LC_ALL': 'C'};
    final result = Process.runSync('ps', const <String>[
      '-A',
      '-o',
      'pid=,ppid=,lstart=',
    ], environment: env);
    if (result.exitCode != 0) {
      return const <ProcessInfo>[];
    }
    return parseProcessTable(result.stdout as String);
  } on Object {
    return const <ProcessInfo>[];
  }
}

/// Recorded worker PIDs whose CLI run is gone and that are still the same
/// orphaned (`ppid == 1`) process.
// mutator-critical
List<int> orphansToKill(List<RunRecord> records, List<ProcessInfo> table) {
  final byPid = <int, ProcessInfo>{for (final p in table) p.pid: p};
  bool same(ProcessInfo recorded) =>
      byPid[recorded.pid]?.start == recorded.start;

  final pids = <int>[];
  for (final record in records) {
    if (same(record.cli)) {
      continue;
    }
    for (final worker in record.workers) {
      if (same(worker) && byPid[worker.pid]!.ppid == 1) {
        pids.add(worker.pid);
      }
    }
  }
  return pids;
}

/// All descendant processes below [rootPid] in [table], guarding against cycles.
// mutator-critical
List<ProcessInfo> descendantsIn(List<ProcessInfo> table, int rootPid) {
  final out = <ProcessInfo>[];
  final pending = <int>[rootPid];
  final seen = <int>{rootPid};
  while (pending.isNotEmpty) {
    final parent = pending.removeLast();
    for (final entry in table) {
      if (entry.ppid == parent && seen.add(entry.pid)) {
        out.add(entry);
        pending.add(entry.pid);
      }
    }
  }
  return out;
}

/// Every descendant PID below [pid] from the live process table.
List<int> descendants(int pid) =>
    descendantsIn(processTable(), pid).map((ProcessInfo p) => p.pid).toList();

/// Sends [signal] (default `SIGKILL`) to each PID, ignoring processes already
/// gone.
void killAll(
  Iterable<int> pids, {
  ProcessSignal signal = ProcessSignal.sigkill,
}) {
  for (final pid in pids) {
    try {
      Process.killPid(pid, signal);
    } on Object {
      // Process already exited.
    }
  }
}

String _recordsDir(String dir) => p.join(dir, 'processes');

/// Writes [record] to `<dir>/processes/<cli.pid>.json`.
void writeRecord(String dir, RunRecord record) {
  final folder = Directory(_recordsDir(dir))..createSync(recursive: true);
  final path = p.join(folder.path, '${record.cli.pid}.json');
  File(path).writeAsStringSync(jsonEncode(record.toJson()));
}

/// Reads all valid run records under `<dir>/processes/`.
List<RecordedRun> readRecords(String dir) {
  final folder = Directory(_recordsDir(dir));
  if (!folder.existsSync()) {
    return const <RecordedRun>[];
  }
  final out = <RecordedRun>[];
  for (final entity in folder.listSync()) {
    if (entity is! File || !entity.path.endsWith('.json')) {
      continue;
    }
    try {
      final decoded = jsonDecode(entity.readAsStringSync());
      if (decoded is Map<String, Object?>) {
        out.add(
          RecordedRun(file: entity.path, record: RunRecord.fromJson(decoded)),
        );
      }
    } on Object {
      // Ignore corrupt or partially written record files.
    }
  }
  return out;
}

/// Reaps orphaned workers left behind by crashed runs and deletes stale
/// record files. Returns the number of processes killed.
int reapOrphans(String dir) {
  final records = readRecords(dir);
  if (records.isEmpty) {
    return 0;
  }
  final table = processTable();
  final toKill = orphansToKill(
    records.map((RecordedRun r) => r.record).toList(),
    table,
  );
  killAll(toKill);
  final alive = <int, String>{for (final p in table) p.pid: p.start};
  for (final entry in records) {
    if (alive[entry.record.cli.pid] != entry.record.cli.start) {
      try {
        File(entry.file).deleteSync();
      } on FileSystemException {
        // Already removed.
      }
    }
  }
  return toKill.length;
}

/// Periodically writes `<dir>/processes/<pid>.json` with this process and its
/// active descendants until the returned cleanup callback is invoked.
void Function() recordProcesses(
  String dir, {
  Duration interval = const Duration(seconds: 2),
  Iterable<int> Function()? extraWorkerPids,
}) {
  void update() {
    final table = processTable();
    ProcessInfo? me;
    for (final entry in table) {
      if (entry.pid == pid) {
        me = entry;
        break;
      }
    }
    if (me == null) {
      return;
    }
    final workers = descendantsIn(table, pid);
    if (extraWorkerPids != null) {
      final seen = <int>{for (final w in workers) w.pid};
      final byPid = <int, ProcessInfo>{for (final p in table) p.pid: p};
      for (final extraPid in extraWorkerPids()) {
        if (seen.add(extraPid) && byPid.containsKey(extraPid)) {
          workers.add(byPid[extraPid]!);
        }
      }
    }
    writeRecord(dir, RunRecord(cli: me, workers: workers));
  }

  update();
  final timer = Timer.periodic(interval, (_) => update());
  return () {
    timer.cancel();
    final recordFile = File(p.join(_recordsDir(dir), '$pid.json'));
    if (recordFile.existsSync()) {
      try {
        recordFile.deleteSync();
      } on FileSystemException {
        // Best-effort removal.
      }
    }
  };
}

/// Active subprocess wrapped in an OS process-tree kill boundary
/// (`setsid`/process group on POSIX, Win32 Job Object on Windows).
final class GuardedProcess {
  GuardedProcess._({
    required this.process,
    required this.usesProcessGroup,
    this._jobObject,
    this._registry,
  });

  final Process process;

  /// Whether [process] was started as its own POSIX session/process group
  /// leader (`pgid == pid`).
  final bool usesProcessGroup;

  final WindowsJobObject? _jobObject;
  final Set<GuardedProcess>? _registry;
  bool _closed = false;

  int get pid => process.pid;

  bool get isClosed => _closed;

  /// Starts [executable] with [arguments] inside an isolated process-tree
  /// boundary when supported by the host OS.
  static Future<GuardedProcess> start(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    Set<GuardedProcess>? registry,
  }) async {
    if (Platform.isWindows) {
      final process = await Process.start(
        executable,
        arguments,
        workingDirectory: workingDirectory,
        environment: environment,
      );
      final job = WindowsJobObject.tryAttach(process.pid);
      final guarded = GuardedProcess._(
        process: process,
        usesProcessGroup: false,
        jobObject: job,
        registry: registry,
      );
      registry?.add(guarded);
      unawaited(process.exitCode.whenComplete(guarded._onExit));
      return guarded;
    }

    final launcher = resolvePosixSetsidCommand(executable, arguments);
    final process = await Process.start(
      launcher.executable,
      launcher.arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    );
    final guarded = GuardedProcess._(
      process: process,
      usesProcessGroup: launcher.usesProcessGroup,
      registry: registry,
    );
    registry?.add(guarded);
    unawaited(process.exitCode.whenComplete(guarded._onExit));
    return guarded;
  }

  /// Terminates the process and every descendant in its process tree.
  void killTree() {
    if (_closed) {
      return;
    }
    _closed = true;
    _registry?.remove(this);

    if (Platform.isWindows) {
      if (_jobObject != null) {
        _jobObject.terminateAndClose();
      } else {
        try {
          Process.runSync('taskkill', <String>[
            '/F',
            '/T',
            '/PID',
            '${process.pid}',
          ]);
        } on Object {
          process.kill(ProcessSignal.sigkill);
        }
      }
      return;
    }

    // Kill descendants discovered in `ps` first, then the process group and
    // root PID so no grandchild survives even if intermediate parents exit.
    final children = descendants(process.pid);
    killAll(children);
    if (usesProcessGroup) {
      try {
        Process.killPid(-process.pid, ProcessSignal.sigkill);
      } on Object {
        // Fall through to killing the leader directly.
      }
    }
    try {
      process.kill(ProcessSignal.sigkill);
    } on Object {
      // Already exited.
    }
  }

  void _onExit() {
    if (_closed) return;
    if (usesProcessGroup) {
      // Descendants can outlive the leader and keep its output pipes open.
      Process.killPid(-pid, ProcessSignal.sigkill);
    }
    _closed = true;
    _registry?.remove(this);
    _jobObject?.terminateAndClose();
  }
}

/// Handle returned by [stopDescendantsOnTermination] to cancel signal hooks.
final class TerminationGuard {
  TerminationGuard._(this._subscriptions);

  final List<StreamSubscription<ProcessSignal>> _subscriptions;

  Future<void> cancel() async {
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
  }
}

/// Exit codes matching POSIX `128 + signal`.
const int sigintExitCode = 130;
const int sigtermExitCode = 143;

/// Installs `SIGINT` (`130`) and `SIGTERM` (`143`) listeners that kill all
/// tracked [activeProcesses] and OS descendants before exiting.
TerminationGuard stopDescendantsOnTermination({
  Iterable<GuardedProcess> activeProcesses = const <GuardedProcess>[],
  void Function()? onBeforeExit,
  void Function(int code)? exitFn,
  void Function(int rootPid)? killDescendantsFn,
  Stream<ProcessSignal>? sigintStream,
  Stream<ProcessSignal>? sigtermStream,
}) {
  final subscriptions = <StreamSubscription<ProcessSignal>>[];
  var handled = false;

  void handleSignal(int code) {
    if (handled) {
      return;
    }
    handled = true;
    for (final proc in activeProcesses.toList()) {
      proc.killTree();
    }
    if (killDescendantsFn != null) {
      killDescendantsFn(pid);
    } else {
      killAll(descendants(pid));
    }
    onBeforeExit?.call();
    if (exitFn != null) {
      exitFn(code);
      return;
    }
    exit(code);
  }

  try {
    final stream = sigintStream ?? ProcessSignal.sigint.watch();
    subscriptions.add(stream.listen((_) => handleSignal(sigintExitCode)));
  } on Object {
    // Signal watching unavailable on current platform/isolate.
  }
  try {
    final stream = sigtermStream ?? ProcessSignal.sigterm.watch();
    subscriptions.add(stream.listen((_) => handleSignal(sigtermExitCode)));
  } on Object {
    // Signal watching unavailable on current platform/isolate.
  }
  return TerminationGuard._(subscriptions);
}

/// Resolves the POSIX `setsid` launcher command for [executable] and [arguments].
({String executable, List<String> arguments, bool usesProcessGroup})
resolvePosixSetsidCommand(
  String executable,
  List<String> arguments, {
  bool Function(String path)? fileExists,
}) {
  final exists = fileExists ?? (String path) => File(path).existsSync();
  if (exists('/usr/bin/perl')) {
    return (
      executable: '/usr/bin/perl',
      arguments: <String>[
        '-MPOSIX=setsid',
        '-e',
        r'setsid() or die $!; exec @ARGV',
        '--',
        executable,
        ...arguments,
      ],
      usesProcessGroup: true,
    );
  }
  if (exists('/usr/bin/setsid')) {
    return (
      executable: '/usr/bin/setsid',
      arguments: <String>[executable, ...arguments],
      usesProcessGroup: true,
    );
  }
  return (
    executable: executable,
    arguments: arguments,
    usesProcessGroup: false,
  );
}

// ---- Windows Job Object FFI bindings (only loaded on Platform.isWindows) ---

typedef _CreateJobObjectCNative = ffi.IntPtr Function(
  ffi.Pointer<ffi.Void> lpJobAttributes,
  ffi.Pointer<ffi.Void> lpName,
);
typedef _CreateJobObjectCDart = int Function(
  ffi.Pointer<ffi.Void> lpJobAttributes,
  ffi.Pointer<ffi.Void> lpName,
);

typedef _SetInfoJobNative = ffi.Int32 Function(
  ffi.IntPtr hJob,
  ffi.Int32 jobObjectInformationClass,
  ffi.Pointer<ffi.Void> lpJobObjectInformation,
  ffi.Uint32 cbJobObjectInformationLength,
);
typedef _SetInfoJobDart = int Function(
  int hJob,
  int jobObjectInformationClass,
  ffi.Pointer<ffi.Void> lpJobObjectInformation,
  int cbJobObjectInformationLength,
);

typedef _OpenProcessNative = ffi.IntPtr Function(
  ffi.Uint32 dwDesiredAccess,
  ffi.Int32 bInheritHandle,
  ffi.Uint32 dwProcessId,
);
typedef _OpenProcessDart = int Function(
  int dwDesiredAccess,
  int bInheritHandle,
  int dwProcessId,
);

typedef _AssignProcessNative = ffi.Int32 Function(
  ffi.IntPtr hJob,
  ffi.IntPtr hProcess,
);
typedef _AssignProcessDart = int Function(int hJob, int hProcess);

typedef _TerminateJobNative = ffi.Int32 Function(
  ffi.IntPtr hJob,
  ffi.Uint32 uExitCode,
);
typedef _TerminateJobDart = int Function(int hJob, int uExitCode);

typedef _CloseHandleNative = ffi.Int32 Function(ffi.IntPtr hObject);
typedef _CloseHandleDart = int Function(int hObject);

/// Thin Win32 Job Object interface (injected in unit tests on POSIX hosts).
abstract interface class Win32JobApi {
  int createJob();
  int openProcess(int pid);
  bool assignProcess(int jobHandle, int processHandle);
  void terminateJob(int jobHandle, int exitCode);
  void closeHandle(int handle);
}

final class _Kernel32JobApi implements Win32JobApi {
  _Kernel32JobApi._(
    this._createJob,
    this._openProcess,
    this._assignProcess,
    this._terminateJob,
    this._closeHandle,
  );

  final _CreateJobObjectCDart _createJob;
  final _OpenProcessDart _openProcess;
  final _AssignProcessDart _assignProcess;
  final _TerminateJobDart _terminateJob;
  final _CloseHandleDart _closeHandle;

  static _Kernel32JobApi? open() {
    try {
      final kernel32 = ffi.DynamicLibrary.open('kernel32.dll');
      kernel32.lookupFunction<_SetInfoJobNative, _SetInfoJobDart>(
        'SetInformationJobObject',
      );
      return _Kernel32JobApi._(
        kernel32.lookupFunction<_CreateJobObjectCNative, _CreateJobObjectCDart>(
          'CreateJobObjectW',
        ),
        kernel32.lookupFunction<_OpenProcessNative, _OpenProcessDart>(
          'OpenProcess',
        ),
        kernel32.lookupFunction<_AssignProcessNative, _AssignProcessDart>(
          'AssignProcessToJobObject',
        ),
        kernel32.lookupFunction<_TerminateJobNative, _TerminateJobDart>(
          'TerminateJobObject',
        ),
        kernel32.lookupFunction<_CloseHandleNative, _CloseHandleDart>(
          'CloseHandle',
        ),
      );
    } on Object {
      return null;
    }
  }

  @override
  int createJob() => _createJob(ffi.nullptr, ffi.nullptr);

  @override
  int openProcess(int pid) => _openProcess(0x0101, 0, pid);

  @override
  bool assignProcess(int jobHandle, int processHandle) =>
      _assignProcess(jobHandle, processHandle) != 0;

  @override
  void terminateJob(int jobHandle, int exitCode) =>
      _terminateJob(jobHandle, exitCode);

  @override
  void closeHandle(int handle) => _closeHandle(handle);
}

/// Windows Job Object handle isolating a spawned process tree.
final class WindowsJobObject {
  WindowsJobObject._(this._handle, this._api);

  final int _handle;
  final Win32JobApi _api;
  bool _closed = false;

  static WindowsJobObject? tryAttach(int pid, [Win32JobApi? api]) {
    final resolvedApi = api ?? _Kernel32JobApi.open();
    if (resolvedApi == null) {
      return null;
    }
    final jobHandle = resolvedApi.createJob();
    if (jobHandle == 0) {
      return null;
    }
    final processHandle = resolvedApi.openProcess(pid);
    if (processHandle == 0) {
      resolvedApi.closeHandle(jobHandle);
      return null;
    }
    final assigned = resolvedApi.assignProcess(jobHandle, processHandle);
    resolvedApi.closeHandle(processHandle);
    if (!assigned) {
      resolvedApi.closeHandle(jobHandle);
      return null;
    }
    return WindowsJobObject._(jobHandle, resolvedApi);
  }

  void terminateAndClose() {
    if (_closed) {
      return;
    }
    _closed = true;
    try {
      _api.terminateJob(_handle, 1);
    } finally {
      _api.closeHandle(_handle);
    }
  }

  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    _api.closeHandle(_handle);
  }
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}
