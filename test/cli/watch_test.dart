import 'dart:async';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/cli/watch.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

final class _ManualTimer implements Timer {
  _ManualTimer(this.duration, this.callback);

  final Duration duration;
  final void Function() callback;
  bool _active = true;
  int _tick = 0;

  @override
  void cancel() {
    _active = false;
  }

  @override
  bool get isActive => _active;

  @override
  int get tick => _tick;

  void fire() {
    if (!_active) {
      return;
    }
    _tick++;
    callback();
  }
}

final class _ManualTimers {
  final List<_ManualTimer> timers = <_ManualTimer>[];

  Timer create(Duration duration, void Function() callback) {
    final timer = _ManualTimer(duration, callback);
    timers.add(timer);
    return timer;
  }

  _ManualTimer get last => timers.last;

  List<_ManualTimer> get active => <_ManualTimer>[
    for (final timer in timers)
      if (timer.isActive) timer,
  ];
}

Future<void> _settle() => pumpEventQueue(times: 25);

Directory _tempDir() {
  final dir = Directory.systemTemp.createTempSync('mutator_watch_');
  addTearDown(() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });
  return dir;
}

void main() {
  group('watch run decision', () {
    test('watchShouldRun truth table', () {
      expect(
        watchShouldRun(
          initial: true,
          refChanged: false,
          changedFiles: 0,
          allIgnored: true,
        ),
        isTrue,
      );
      expect(
        watchShouldRun(
          initial: false,
          refChanged: true,
          changedFiles: 0,
          allIgnored: true,
        ),
        isTrue,
      );
      expect(
        watchShouldRun(
          initial: false,
          refChanged: false,
          changedFiles: 2,
          allIgnored: false,
        ),
        isTrue,
      );
      expect(
        watchShouldRun(
          initial: false,
          refChanged: false,
          changedFiles: 2,
          allIgnored: true,
        ),
        isFalse,
      );
      expect(
        watchShouldRun(
          initial: false,
          refChanged: false,
          changedFiles: 0,
          allIgnored: false,
        ),
        isFalse,
      );
    });
  });

  group('watch path filters', () {
    const root = '/project';

    test('ignored directory segments are filtered', () {
      for (final dir in const <String>[
        '.git',
        'node_modules',
        '.mutator',
        '.tmp',
        '.next',
        '.cache',
        'coverage',
        'test-results',
        'playwright-report',
      ]) {
        expect(
          isIgnoredWatchPath(root, p.join(root, dir, 'x.dart')),
          isTrue,
          reason: dir,
        );
      }
      expect(isIgnoredWatchPath(root, '/project/lib/a.dart'), isFalse);
      expect(isIgnoredWatchPath(root, 'lib/a.dart'), isFalse);
      expect(isIgnoredWatchPath(root, '/project/.mutator-work/a'), isTrue);
    });

    test('extra ignored absolute directories are filtered', () {
      expect(
        isIgnoredWatchPath(
          root,
          '/project/reports/a.html',
          extraIgnoredAbsolute: const <String>{'/project/reports'},
        ),
        isTrue,
      );
      expect(
        isIgnoredWatchPath(
          root,
          '/project/reports',
          extraIgnoredAbsolute: const <String>{'/project/reports'},
        ),
        isTrue,
      );
      expect(
        isIgnoredWatchPath(
          root,
          '/project/reports2/a.html',
          extraIgnoredAbsolute: const <String>{'/project/reports'},
        ),
        isFalse,
      );
    });
  });

  group('git helpers', () {
    test('gitRefPaths finds HEAD and refs in a repository', () {
      final dir = _tempDir();
      final init = Process.runSync('git', const <String>[
        'init',
      ], workingDirectory: dir.path);
      expect(init.exitCode, 0);
      final refs = gitRefPaths(dir.path);
      expect(refs, isNotEmpty);
      expect(refs.any((String path) => p.basename(path) == 'HEAD'), isTrue);
      expect(gitRefPaths(p.join(dir.path, 'not-a-repo')), isEmpty);
    });

    test('allIgnoredByGit detects all, mixed and non-ignored sets', () async {
      final dir = _tempDir();
      expect(
        Process.runSync('git', const <String>[
          'init',
        ], workingDirectory: dir.path).exitCode,
        0,
      );
      File(p.join(dir.path, '.gitignore'))
          .writeAsStringSync('*.log\nignored/\n');
      Directory(p.join(dir.path, 'ignored')).createSync();
      File(p.join(dir.path, 'ignored', 'a.txt')).writeAsStringSync('a');
      File(p.join(dir.path, 'debug.log')).writeAsStringSync('x');
      File(p.join(dir.path, 'keep.dart')).writeAsStringSync('x');
      expect(
        await allIgnoredByGit(dir.path, <String>{'debug.log', 'ignored/a.txt'}),
        isTrue,
      );
      expect(
        await allIgnoredByGit(dir.path, <String>{'debug.log', 'keep.dart'}),
        isFalse,
      );
      expect(await allIgnoredByGit(dir.path, <String>{'keep.dart'}), isFalse);
      expect(await allIgnoredByGit(dir.path, <String>{}), isFalse);
      expect(
        await allIgnoredByGit(p.join(dir.path, 'missing'), <String>{'a'}),
        isFalse,
      );
    });
  });

  group('WatchDriver', () {
    test(
      'wait-for-ready, initial throttle, and fixed trailing window',
      () async {
        final timers = _ManualTimers();
        final runs = <String>[];
        final driver = WatchDriver(
          throttleMs: 2000,
          runOnce: () async => runs.add('run'),
          shouldRun: (Set<String> files) async => true,
          log: (_) {},
          timerFactory: timers.create,
        );
        final loop = driver.run();
        driver.handleFileChange('early.dart');
        expect(timers.timers, isEmpty);
        driver.ready();
        expect(timers.timers, hasLength(1));
        expect(timers.last.duration, const Duration(milliseconds: 2000));
        driver.handleFileChange('also-early.dart');
        expect(timers.timers, hasLength(1));
        timers.last.fire();
        await _settle();
        expect(runs, hasLength(1));
        driver.handleFileChange('a.dart');
        expect(timers.timers, hasLength(2));
        driver.handleFileChange('b.dart');
        expect(timers.timers, hasLength(2));
        timers.last.fire();
        await _settle();
        expect(runs, hasLength(1));
        driver.stop();
        await loop;
      },
    );

    test('edits during a slow run latch one immediate follow-up', () async {
      final timers = _ManualTimers();
      final runs = <String>[];
      final runCompleters = <Completer<void>>[];
      final changedSets = <Set<String>>[];
      final driver = WatchDriver(
        throttleMs: 2000,
        runOnce: () {
          runs.add('run${runs.length + 1}');
          final completer = Completer<void>();
          runCompleters.add(completer);
          return completer.future;
        },
        shouldRun: (Set<String> files) async {
          changedSets.add(Set<String>.of(files));
          return false;
        },
        log: (_) {},
        timerFactory: timers.create,
      );
      final loop = driver.run();
      driver.ready();
      timers.last.fire();
      await _settle();
      expect(runs, equals(<String>['run1']));
      expect(runCompleters, hasLength(1));

      driver.handleFileChange('a.dart');
      expect(timers.timers, hasLength(2));
      driver.handleFileChange('b.dart');
      expect(timers.timers, hasLength(2));
      timers.last.fire();
      runCompleters[0].complete();
      await _settle();
      expect(runs, equals(<String>['run1', 'run2']));
      expect(
        changedSets,
        equals(<Set<String>>[
          <String>{'a.dart', 'b.dart'},
        ]),
      );
      expect(runCompleters, hasLength(2));

      driver.handleFileChange('c.dart');
      expect(timers.timers, hasLength(3));
      runCompleters[1].complete();
      await _settle();
      expect(runs, hasLength(2));
      timers.last.fire();
      await _settle();
      expect(runs, equals(<String>['run1', 'run2', 'run3']));
      runCompleters[2].complete();
      driver.stop();
      await loop;
    });

    test(
      'ignored changes do not run and can be followed by a real edit',
      () async {
        final timers = _ManualTimers();
        var runCount = 0;
        final calls = <Set<String>>[];
        final driver = WatchDriver(
          throttleMs: 100,
          runOnce: () async {
            runCount++;
          },
          shouldRun: (Set<String> files) async {
            calls.add(Set<String>.of(files));
            return files.every((String file) => file.endsWith('.log'));
          },
          log: (_) {},
          timerFactory: timers.create,
        );
        final loop = driver.run();
        driver.ready();
        timers.last.fire();
        await _settle();
        expect(runCount, 1);
        driver.handleFileChange('debug.log');
        timers.last.fire();
        await _settle();
        expect(runCount, 1);
        expect(
          calls,
          equals(<Set<String>>[
            <String>{'debug.log'},
          ]),
        );
        driver.handleFileChange('lib/a.dart');
        timers.last.fire();
        await _settle();
        expect(runCount, 2);
        expect(calls.last, equals(<String>{'lib/a.dart'}));
        driver.stop();
        await loop;
      },
    );

    test(
      'git ref changes trigger a run without calling the file filter',
      () async {
        final timers = _ManualTimers();
        var runs = 0;
        var filters = 0;
        final driver = WatchDriver(
          throttleMs: 100,
          runOnce: () async {
            runs++;
          },
          shouldRun: (Set<String> files) async {
            filters++;
            return true;
          },
          log: (_) {},
          timerFactory: timers.create,
        );
        final loop = driver.run();
        driver.ready();
        timers.last.fire();
        await _settle();
        expect(runs, 1);
        driver.handleRefChange();
        timers.last.fire();
        await _settle();
        expect(runs, 2);
        expect(filters, 0);
        driver.stop();
        await loop;
      },
    );

    test('stop cancels the armed timer and ends the loop', () async {
      final timers = _ManualTimers();
      var runs = 0;
      final driver = WatchDriver(
        throttleMs: 100,
        runOnce: () async {
          runs++;
        },
        shouldRun: (_) async => true,
        log: (_) {},
        timerFactory: timers.create,
      );
      final loop = driver.run();
      driver.ready();
      expect(driver.hasPendingTimer, isTrue);
      driver.stop();
      expect(driver.hasPendingTimer, isFalse);
      expect(timers.last.isActive, isFalse);
      await loop;
      expect(runs, 0);
    });

    test('watcher errors propagate out of the loop', () async {
      final timers = _ManualTimers();
      final driver = WatchDriver(
        throttleMs: 100,
        runOnce: () async {},
        shouldRun: (_) async => true,
        log: (_) {},
        timerFactory: timers.create,
      );
      final loop = driver.run();
      driver.ready();
      driver.fail(StateError('watch blew up'), StackTrace.current);
      await expectLater(loop, throwsA(isA<StateError>()));
    });

    test('runOnce errors propagate', () async {
      final timers = _ManualTimers();
      final driver = WatchDriver(
        throttleMs: 100,
        runOnce: () async => throw StateError('run failed'),
        shouldRun: (_) async => true,
        log: (_) {},
        timerFactory: timers.create,
      );
      final loop = driver.run();
      driver.ready();
      timers.last.fire();
      await expectLater(loop, throwsA(isA<StateError>()));
    });
  });

  group('kiri_check PBT invariants', () {
    property('watchShouldRun matches its boolean formula', () {
      forAll(
        combine4(boolean(), boolean(), integer(min: 0, max: 20), boolean()),
        ((bool initial, bool refChanged, int count, bool allIgnored) state) {
          final (bool isInitial, bool ref, int files, bool ignored) = state;
          expect(
            watchShouldRun(
              initial: isInitial,
              refChanged: ref,
              changedFiles: files,
              allIgnored: ignored,
            ),
            equals(isInitial || ref || (files > 0 && !ignored)),
          );
        },
      );
    });

    property('ignored directory segments always filter any descendant', () {
      final dirs = ignoredWatchDirs.toList()..sort();
      forAll(
        combine2(
          integer(min: 0, max: dirs.length - 1),
          integer(min: 0, max: 5),
        ),
        ((int dirIndex, int depth) values) {
          final dir = dirs[values.$1];
          final segments = <String>[
            'lib',
            for (var i = 0; i < values.$2; i++) 'sub$i',
            dir,
            'file.dart',
          ];
          expect(
            isIgnoredWatchPath('/root', '/root/${segments.join('/')}'),
            isTrue,
          );
        },
      );
    });

    property(
      'throttle arms at most one timer and keeps it until fired or stopped',
      () {
        forAll(
          list(
            constantFrom(const <String>['a.dart', 'b.dart', 'c.dart']),
            minLength: 1,
            maxLength: 8,
          ),
          (List<String> paths) {
            final timers = _ManualTimers();
            final driver = WatchDriver(
              throttleMs: 500,
              runOnce: () async {},
              shouldRun: (_) async => false,
              log: (_) {},
              timerFactory: timers.create,
            );
            driver.ready();
            expect(timers.timers, hasLength(1));
            for (final path in paths) {
              driver.handleFileChange(path);
            }
            expect(timers.timers, hasLength(1));
            expect(timers.last.isActive, isTrue);
            driver.stop();
            expect(timers.last.isActive, isFalse);
          },
        );
      },
    );
  });
}
