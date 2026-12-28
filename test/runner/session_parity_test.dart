import 'dart:io';

import 'package:mutator_dart/src/core/runner_contract.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/runner/dart_test_session.dart';
import 'package:mutator_dart/src/runner/kernel_session.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart' hide TestLocation;

bool get _mutationSwitching =>
    (Platform.environment['MUTATOR_ACTIVE'] ?? '').isNotEmpty;

String _dartExe() {
  final exe = Platform.resolvedExecutable;
  return p.basenameWithoutExtension(exe).toLowerCase() == 'dart' ? exe : 'dart';
}

Future<void> _copyDir(String src, String dst) async {
  await Directory(dst).create(recursive: true);
  await for (final entity in Directory(src).list(followLinks: false)) {
    final base = p.basename(entity.path);
    final target = p.join(dst, base);
    if (entity is Directory) {
      await _copyDir(entity.path, target);
    } else if (entity is File) {
      await entity.copy(target);
    }
  }
}

Future<void> _pubGet(String dir) async {
  var result = await Process.run(_dartExe(), const <String>[
    'pub',
    'get',
    '--offline',
  ], workingDirectory: dir);
  if (result.exitCode != 0) {
    result = await Process.run(_dartExe(), const <String>[
      'pub',
      'get',
    ], workingDirectory: dir);
  }
  expect(
    result.exitCode,
    0,
    reason: 'dart pub get failed in $dir:\n${result.stdout}\n${result.stderr}',
  );
}

final class _Selector {
  const _Selector({
    required this.file,
    required this.scopeId,
    required this.mutator,
    this.original,
    this.replacement,
    this.timeoutMs = 15000,
    this.hitLimit,
  });

  final String file;
  final String scopeId;
  final String mutator;
  final String? original;
  final String? replacement;
  final double timeoutMs;
  final int? hitLimit;

  bool matches(Mutant mutant) {
    if (mutant.ignored != null) {
      return false;
    }
    if (!mutant.file.endsWith(file)) {
      return false;
    }
    if (mutant.scope.id != scopeId || mutant.mutator != mutator) {
      return false;
    }
    if (original != null && mutant.original != original) {
      return false;
    }
    if (replacement != null && mutant.replacement != replacement) {
      return false;
    }
    return true;
  }

  @override
  String toString() =>
      'Selector($file:$scopeId:$mutator $original->$replacement)';
}

Map<String, Object?> _verdictFromResult(
  MutantRunResult result,
) => <String, Object?>{
  'status': result.status.wireName,
  'killedBy': result.killedBy,
  if (result.timeoutCause != null)
    'timeoutCause': result.timeoutCause!.wireName,
  if (result.reason != null) 'reason': result.reason,
  if (result.attribution != null) 'attribution': result.attribution!.toJson(),
};

Map<String, Object?> _noCoverageVerdict() => <String, Object?>{
  'status': MutantStatus.noCoverage.wireName,
  'killedBy': const <String>[],
};

Future<Map<String, Map<String, Object?>>> _runParity({
  required String packageName,
  required String sourceDir,
  required List<_Selector> selectors,
}) async {
  final tmp = await Directory.systemTemp.createTemp(
    'mutator_parity_${packageName}_',
  );
  final root = p.join(tmp.path, packageName);
  await _copyDir(sourceDir, root);
  await _pubGet(root);

  final dartSession = await DartTestSession.create(
    root: root,
    maxWorkers: 1,
    earlyExit: false,
    reapOrphansOnStart: false,
  );
  final kernelSession = KernelIsolateSession(rootDir: root);
  try {
    final directVerdicts = await _collectVerdicts(dartSession, selectors);
    final kernelVerdicts = await _collectVerdicts(kernelSession, selectors);
    expect(
      kernelVerdicts,
      equals(directVerdicts),
      reason:
          'KernelIsolateSession verdict map must match DartTestSession '
          'exactly for $packageName',
    );
    expect(directVerdicts, hasLength(selectors.length));
    return directVerdicts;
  } finally {
    await kernelSession.close();
    await dartSession.close();
    if (tmp.existsSync()) {
      await tmp.delete(recursive: true);
    }
  }
}

Future<Map<String, Map<String, Object?>>> _collectVerdicts(
  Session session,
  List<_Selector> selectors,
) async {
  final allMutants = session.mutants();
  final selected = <String, ({Mutant mutant, _Selector selector})>{};
  for (final selector in selectors) {
    final matches = allMutants.where(selector.matches).toList();
    expect(
      matches,
      hasLength(1),
      reason:
          'Expected exactly one mutant for $selector, found ${matches.length}',
    );
    final mutant = matches.single;
    selected[mutant.key] = (mutant: mutant, selector: selector);
  }
  final dry = await session.dryRun();
  expect(dry.failed, isEmpty, reason: 'baseline must pass');
  final verdicts = <String, Map<String, Object?>>{};
  for (final entry in selected.entries) {
    final key = entry.key;
    final selector = entry.value.selector;
    final tests = dry.coverage[key] ?? const <String>[];
    if (tests.isEmpty) {
      verdicts[key] = _noCoverageVerdict();
      continue;
    }
    final ordered = List<String>.of(tests)..sort();
    final result = await session.runMutant(
      key,
      ordered,
      RunMutantOptions(
        timeoutMs: selector.timeoutMs,
        hitLimit: selector.hitLimit,
        earlyExit: false,
      ),
    );
    verdicts[key] = _verdictFromResult(result);
  }
  return verdicts;
}

void main() {
  if (_mutationSwitching) {
    test(
      'skipped during self-hosted mutation run',
      () {},
      skip: 'heavy subprocess test',
    );
    return;
  }
  test(
    'DartTestSession and KernelIsolateSession produce identical verdict maps',
    timeout: const Timeout(Duration(seconds: 180)),
    () async {
      final fixtures = p.join(
        Directory.current.path,
        'test',
        'fixtures',
        'dart_projects',
      );
      final basicVerdicts = await _runParity(
        packageName: 'basic_pkg',
        sourceDir: p.join(fixtures, 'basic_pkg'),
        selectors: const <_Selector>[
          _Selector(
            file: 'lib/basic_pkg.dart',
            scopeId: 'add',
            mutator: 'ArithmeticOperator',
            original: '+',
          ),
          _Selector(
            file: 'lib/basic_pkg.dart',
            scopeId: 'survivedArithmetic',
            mutator: 'ArithmeticOperator',
            original: '+',
          ),
          _Selector(
            file: 'lib/basic_pkg.dart',
            scopeId: 'uncoveredHelper',
            mutator: 'ArithmeticOperator',
            original: '*',
          ),
        ],
      );
      final loopVerdicts = await _runParity(
        packageName: 'loop_pkg',
        sourceDir: p.join(fixtures, 'loop_pkg'),
        selectors: const <_Selector>[
          _Selector(
            file: 'lib/loop_pkg.dart',
            scopeId: 'countUp',
            mutator: 'UpdateOperator',
            original: '++',
            hitLimit: 50,
          ),
          _Selector(
            file: 'lib/loop_pkg.dart',
            scopeId: 'slowOnZero',
            mutator: 'ConditionalExpression',
            replacement: 'false',
            timeoutMs: 1000,
          ),
        ],
      );

      final statuses = <String>{
        for (final verdict in <Map<String, Object?>>[
          ...basicVerdicts.values,
          ...loopVerdicts.values,
        ])
          verdict['status']! as String,
      };
      expect(
        statuses,
        containsAll(<String>['Killed', 'Survived', 'NoCoverage', 'Timeout']),
      );
      final timeoutCauses = <String>{
        for (final verdict in <Map<String, Object?>>[
          ...basicVerdicts.values,
          ...loopVerdicts.values,
        ])
          if (verdict['timeoutCause'] != null)
            verdict['timeoutCause']! as String,
      };
      expect(timeoutCauses, <String>{'hitLimit', 'time'});

      final combined = <String, Object?>{...basicVerdicts, ...loopVerdicts};
      expect(combined, hasLength(5));
      final statusByName = <String, String>{
        for (final entry in combined.entries)
          entry.key:
              (entry.value! as Map<String, Object?>)['status']! as String,
      };
      for (final expected in <String>[
        'Killed',
        'Survived',
        'NoCoverage',
        'Timeout',
      ]) {
        expect(statusByName.values, contains(expected));
      }
    },
  );
}
