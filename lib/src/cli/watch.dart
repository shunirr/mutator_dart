// Reruns mutation testing on source edits with throttling, a follow-up latch
// for edits during a run, and a Git-ignore / directory filter.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';

import '../git/git_client.dart';

/// Directory names never treated as source edits.
const Set<String> ignoredWatchDirs = <String>{
  '.git',
  '.dart_tool',
  'build',
  'node_modules',
  '.mutator',
  '.tmp',
  '.next',
  '.cache',
  'coverage',
  'test-results',
  'playwright-report',
};

/// Creates timers for [WatchDriver]; injectable for deterministic tests.
typedef WatchTimerFactory = Timer Function(
  Duration duration,
  void Function() callback,
);

Timer _defaultTimer(Duration duration, void Function() callback) =>
    Timer(duration, callback);

/// Pure decision for whether a wake-up should start a mutation run.
bool watchShouldRun({
  required bool initial,
  required bool refChanged,
  required int changedFiles,
  required bool allIgnored,
}) => initial || refChanged || (changedFiles > 0 && !allIgnored);

/// Throttled watch loop: runs initially after one throttle window, batches
/// edits in fixed trailing windows, and latches follow-up runs for edits that
/// arrive while a run is in progress.
final class WatchDriver {
  WatchDriver({
    required this.throttleMs,
    required this._runOnce,
    required this._shouldRun,
    required this._log,
    WatchTimerFactory? timerFactory,
  }) : _timerFactory = timerFactory ?? _defaultTimer;

  final int throttleMs;
  final Future<void> Function() _runOnce;
  final Future<bool> Function(Set<String> changed) _shouldRun;
  final void Function(String message) _log;
  final WatchTimerFactory _timerFactory;

  final Set<String> _changed = <String>{};
  bool _initial = true;
  bool _ready = false;
  bool _stopped = false;
  bool _refChanged = false;
  Object? _error;
  StackTrace? _errorStack;
  Timer? _timer;
  Completer<void> _wake = Completer<void>();

  /// Whether a throttle timer is currently armed.
  bool get hasPendingTimer => _timer != null;

  /// Records a changed file path (relative to the watch root).
  void handleFileChange(String path) {
    _changed.add(path);
    if (!_initial) {
      _schedule();
    }
  }

  /// Records a change to a watched Git ref (HEAD, refs, packed-refs).
  void handleRefChange() {
    _refChanged = true;
    if (!_initial) {
      _schedule();
    }
  }

  /// Marks the underlying watchers ready and starts the initial throttle.
  void ready() {
    _ready = true;
    _schedule();
  }

  /// Reports a watcher error, waking and failing the loop.
  void fail(Object error, StackTrace stackTrace) {
    _error ??= error;
    _errorStack ??= stackTrace;
    if (!_wake.isCompleted) {
      _wake.complete();
    }
  }

  /// Stops the loop and releases the timer.
  void stop() {
    _stopped = true;
    _timer?.cancel();
    _timer = null;
    if (!_wake.isCompleted) {
      _wake.complete();
    }
  }

  void _schedule() {
    if (!_ready || _stopped || _timer != null) {
      return;
    }
    _timer = _timerFactory(Duration(milliseconds: throttleMs), () {
      if (!_wake.isCompleted) {
        _wake.complete();
      }
    });
  }

  /// Runs the watch loop until [stop] or an error.
  Future<void> run() async {
    while (true) {
      await _wake.future;
      if (_stopped) {
        return;
      }
      if (_error != null) {
        Error.throwWithStackTrace(_error!, _errorStack ?? StackTrace.current);
      }
      final isInitial = _initial;
      _initial = false;
      final hadRef = _refChanged;
      _refChanged = false;
      final files = Set<String>.of(_changed);
      _changed.clear();
      _timer = null;
      _wake = Completer<void>();
      final allIgnored = files.isEmpty ? true : await _shouldRun(files);
      final shouldRun = watchShouldRun(
        initial: isInitial,
        refChanged: hadRef,
        changedFiles: files.length,
        allIgnored: allIgnored,
      );
      if (_stopped) {
        return;
      }
      if (!shouldRun) {
        continue;
      }
      _log('watch: running mutation tests');
      await _runOnce();
      _log('watch: waiting for changes (Ctrl-C to stop)');
    }
  }
}

/// Whether [path] lies inside an ignored directory (or extra ignored path).
bool isIgnoredWatchPath(
  String root,
  String path, {
  Set<String> extraIgnoredAbsolute = const <String>{},
}) {
  final normalized = p.normalize(path);
  for (final ignored in extraIgnoredAbsolute) {
    final dir = p.normalize(ignored);
    if (normalized == dir || p.isWithin(dir, normalized)) {
      return true;
    }
  }
  final rel = p.isAbsolute(normalized)
      ? p.relative(normalized, from: root)
      : normalized;
  for (final part in p.split(rel)) {
    if (ignoredWatchDirs.contains(part)) {
      return true;
    }
    if (part.startsWith('.mutator')) {
      return true;
    }
  }
  return false;
}

/// Watched Git metadata paths that can change `--since` without a working-tree edit.
List<String> gitRefPaths(String root, {Map<String, String>? environment}) {
  try {
    final gitDir = runGit(root, const <String>[
      'rev-parse',
      '--path-format=absolute',
      '--git-dir',
    ], environment: environment).trim();
    final common = runGit(root, const <String>[
      'rev-parse',
      '--path-format=absolute',
      '--git-common-dir',
    ], environment: environment).trim();
    final candidates = <String>[
      p.join(gitDir, 'HEAD'),
      p.join(common, 'refs'),
      p.join(common, 'packed-refs'),
    ];
    return <String>[
      for (final path in candidates)
        if (FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound)
          path,
    ];
  } on Object {
    return const <String>[];
  }
}

/// Whether every path in [files] is ignored by Git.
Future<bool> allIgnoredByGit(
  String root,
  Set<String> files, {
  Map<String, String>? environment,
}) async {
  if (files.isEmpty) {
    return false;
  }
  final Process process;
  try {
    process = await Process.start(
      'git',
      const <String>['check-ignore', '-z', '--stdin'],
      workingDirectory: root,
      environment: gitEnvironment(environment ?? Platform.environment),
      includeParentEnvironment: false,
    );
  } on ProcessException {
    return false;
  }
  final stdoutFuture = process.stdout.transform(utf8.decoder).join();
  final stderrFuture = process.stderr.drain<void>();
  try {
    process.stdin.write('${files.join('\u0000')}\u0000');
    await process.stdin.close();
  } on Object {
    // Git may exit early for an unusual path; the exit status decides.
  }
  final code = await process.exitCode;
  final output = await stdoutFuture;
  await stderrFuture;
  final ignored = output
      .split('\u0000')
      .where((String entry) => entry.isNotEmpty)
      .length;
  return code == 0 && ignored == files.length;
}

/// Watches [root] and calls [runOnce] after throttled changes until stopped.
///
/// [runOnce] is provided by the CLI so it can spawn a fresh child process with
/// the same arguments and reload configuration, plugins and compiled code.
Future<void> runWatch({
  required String root,
  required int throttleMs,
  required Future<void> Function() runOnce,
  required void Function(String message) log,
  Map<String, String>? environment,
  Set<String> extraIgnoredAbsolute = const <String>{},
  WatchTimerFactory? timerFactory,
}) async {
  final refs = gitRefPaths(root, environment: environment);
  final watchers = <Watcher>[];
  final subscriptions = <StreamSubscription<WatchEvent>>[];

  Future<bool> ignoredByGit(Set<String> files) =>
      allIgnoredByGit(root, files, environment: environment);

  final driver = WatchDriver(
    throttleMs: throttleMs,
    runOnce: runOnce,
    shouldRun: (Set<String> files) async {
      if (refs.isEmpty) {
        return false;
      }
      return ignoredByGit(files);
    },
    log: log,
    timerFactory: timerFactory,
  );

  try {
    final rootWatcher = Watcher(root);
    watchers.add(rootWatcher);
    subscriptions.add(
      rootWatcher.events.listen(
        (WatchEvent event) {
          final path = p.normalize(event.path);
          if (event.type == ChangeType.ADD || event.type == ChangeType.REMOVE) {
            if (FileSystemEntity.isDirectorySync(path)) {
              return;
            }
          }
          if (isIgnoredWatchPath(
            root,
            path,
            extraIgnoredAbsolute: extraIgnoredAbsolute,
          )) {
            return;
          }
          driver.handleFileChange(p.relative(path, from: root));
        },
        onError: (Object error, StackTrace stackTrace) {
          driver.fail(error, stackTrace);
        },
        cancelOnError: false,
      ),
    );
    for (final refPath in refs) {
      final watcher = Watcher(refPath);
      watchers.add(watcher);
      subscriptions.add(
        watcher.events.listen(
          (WatchEvent event) {
            final path = p.normalize(event.path);
            if (p.basename(path).endsWith('.lock')) {
              return;
            }
            if (event.type == ChangeType.ADD ||
                event.type == ChangeType.REMOVE) {
              if (FileSystemEntity.isDirectorySync(path)) {
                return;
              }
            }
            driver.handleRefChange();
          },
          onError: (Object error, StackTrace stackTrace) {
            driver.fail(error, stackTrace);
          },
          cancelOnError: false,
        ),
      );
    }
    await Future.wait<void>(<Future<void>>[
      for (final watcher in watchers) watcher.ready,
    ]);
    log('watch: ready (throttle $throttleMs ms)');
    driver.ready();
    final loop = driver.run();
    // Resolve the `watch: ready` future before waiting on the infinite loop.
    await loop;
  } finally {
    driver.stop();
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
  }
}

/// Spawns a fresh CLI child process for one watch run.
Future<Process> spawnWatchChild(
  String workingDirectory,
  List<String> args,
  Map<String, String> environment,
) {
  final script = Platform.script;
  final scriptPath = script.scheme == 'file' ? script.toFilePath() : null;
  final isVmScript =
      scriptPath != null &&
      scriptPath != Platform.resolvedExecutable &&
      (script.path.endsWith('.dart') ||
          script.path.endsWith('.snapshot') ||
          script.path.endsWith('.dill'));
  return Process.start(
    Platform.resolvedExecutable,
    <String>[if (isVmScript) scriptPath, ...args],
    workingDirectory: workingDirectory,
    environment: <String, String>{...environment, 'MUTATOR_WATCH_CHILD': '1'},
    mode: ProcessStartMode.inheritStdio,
  );
}

/// Watches [root] and spawns a child CLI run on each throttled change.
Future<void> runWatchCommand({
  String? workingDirectory,
  required String root,
  required int throttleMs,
  required List<String> args,
  required Map<String, String> environment,
  required void Function(String message) log,
  Set<String> extraIgnoredAbsolute = const <String>{},
  Future<Process> Function(String workingDirectory, List<String> args)?
  startChild,
}) async {
  final childDirectory = workingDirectory ?? Directory.current.path;
  Process? activeChild;
  try {
    await runWatch(
      root: root,
      throttleMs: throttleMs,
      runOnce: () async {
        final child = startChild != null
            ? await startChild(childDirectory, args)
            : await spawnWatchChild(childDirectory, args, environment);
        activeChild = child;
        try {
          await child.exitCode;
        } finally {
          if (identical(activeChild, child)) {
            activeChild = null;
          }
        }
      },
      log: log,
      environment: environment,
      extraIgnoredAbsolute: extraIgnoredAbsolute,
    );
  } finally {
    final child = activeChild;
    if (child != null) {
      child.kill(ProcessSignal.sigterm);
    }
  }
}
