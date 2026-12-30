// Unified deterministic verification runner for mutator_dart.

import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';

Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption(
      'stage',
      allowed: const <String>[
        'scaffold',
        'module',
        'pre-commit',
        'pre-push',
        'ci-minimal',
        'full',
      ],
      defaultsTo: 'full',
      help: 'Verification stage to execute.',
    )
    ..addOption(
      'since',
      defaultsTo: 'origin/main',
      help: 'Mutation comparison ref.',
    )
    ..addMultiOption(
      'target',
      help:
          'Target Dart source file(s) for mutation gate (module/full stages).',
    )
    ..addMultiOption(
      'test',
      help: 'Test file(s) or directory(ies) to execute (module stage).',
    )
    ..addOption(
      'min-score',
      defaultsTo: '90',
      help: 'Minimum mutation score percentage for the mutation gate.',
    )
    ..addFlag(
      'skip-mutation',
      negatable: false,
      help: 'Skip the mutation gate step.',
    )
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Show usage.');

  late final ArgResults args;
  try {
    args = parser.parse(arguments);
  } on FormatException catch (e) {
    stderr.writeln('Error: ${e.message}');
    stderr.writeln(parser.usage);
    exitCode = 1;
    return;
  }

  if (args.flag('help')) {
    stdout.writeln(
      'Usage: dart run tool/verify.dart [--stage pre-commit|pre-push|ci-minimal|full|scaffold|module]',
    );
    stdout.writeln(parser.usage);
    return;
  }

  final stage = args.option('stage')!;
  final dartExe = Platform.resolvedExecutable;
  final skipMutation = args.flag('skip-mutation');
  final minScore = args.option('min-score')!;

  stdout.writeln('[verify] Stage: $stage');
  stdout.writeln('[verify] Dart executable: $dartExe');

  if (stage == 'pre-commit') {
    if (!await _runStep('staged formatting', 'bash', [
      '.githooks/pre-commit',
    ])) {
      exitCode = 1;
    }
    return;
  }

  // 1. Format check across existing Dart source directories
  final formatDirs = <String>[
    for (final dir in const <String>['lib', 'bin', 'test', 'tool', 'specs'])
      if (Directory(dir).existsSync()) dir,
  ];
  if (!await _runStep('dart format', dartExe, <String>[
    'format',
    '--output=none',
    '--set-exit-if-changed',
    ...formatDirs,
  ])) {
    exitCode = 1;
    return;
  }

  // 2. Strict static analysis
  if (!await _runStep('dart analyze', dartExe, const <String>[
    'analyze',
    '--fatal-infos',
  ])) {
    exitCode = 1;
    return;
  }

  // 3. Stage-specific verification
  switch (stage) {
    case 'scaffold':
      if (!_verifyGoldenFixtures()) {
        exitCode = 1;
        return;
      }
      if (!await _runStep('dart test (types_test)', dartExe, const <String>[
        'test',
        'test/core/types_test.dart',
      ])) {
        exitCode = 1;
        return;
      }
      if (!skipMutation) {
        if (!await _runStep(
          'bootstrap mutation gate (types.dart >= $minScore%)',
          dartExe,
          <String>[
            'run',
            'tool/bootstrap_mutate.dart',
            '--target',
            'lib/src/core/types.dart',
            '--test',
            'test/core/types_test.dart',
            '--min-score',
            minScore,
          ],
        )) {
          exitCode = 2;
          return;
        }
      }
    case 'module':
      final targets = args.multiOption('target');
      final tests = args.multiOption('test');
      if (tests.isEmpty) {
        stderr.writeln(
          '[verify] Error: --test is required for --stage module.',
        );
        exitCode = 1;
        return;
      }
      if (!await _runStep('dart test (module)', dartExe, <String>[
        'test',
        ...tests,
      ])) {
        exitCode = 1;
        return;
      }
      if (!skipMutation && targets.isNotEmpty) {
        if (!await _runStep(
          'bootstrap mutation gate (module >= $minScore%)',
          dartExe,
          <String>[
            'run',
            'tool/bootstrap_mutate.dart',
            for (final t in targets) ...<String>['--target', t],
            for (final t in tests) ...<String>['--test', t],
            '--min-score',
            minScore,
          ],
        )) {
          exitCode = 2;
          return;
        }
      }
    case 'ci-minimal':
    case 'pre-push':
    case 'full':
      if (!_verifyGoldenFixtures()) {
        exitCode = 1;
        return;
      }
      final since = args.option('since')!;
      final targets = args.multiOption('target');
      final tests = args.multiOption('test');
      final bootstrap =
          stage == 'full' && targets.isNotEmpty && tests.isNotEmpty;
      for (final command in verificationCommands(
        stage,
        since,
        skipMutation: skipMutation || bootstrap,
      )) {
        // The mutator collects coverage even when its source diff is empty.
        if (stage == 'pre-push' &&
            command.contains('bin/mutator.dart') &&
            Process.runSync('git', [
                  'diff',
                  '--quiet',
                  since,
                  '--',
                  'lib',
                  'mutator.yaml',
                  'mutator.accepted.json',
                ]).exitCode ==
                0) {
          stdout.writeln(
            '[verify] No mutation source or policy changes since $since.',
          );
          continue;
        }
        if (command.first == 'bash' &&
            stage == 'pre-push' &&
            !_formalAvailable()) {
          stderr.writeln(
            '[verify] Skipping Quint: install Node, Java and npm ci --ignore-scripts.',
          );
          continue;
        }
        if (!await _runStep(
          command.join(' '),
          command.first == 'dart' ? dartExe : command.first,
          command.sublist(1),
        )) {
          exitCode = command.contains('bin/mutator.dart') ? 2 : 1;
          return;
        }
      }
      if (!skipMutation && bootstrap) {
        if (!await _runStep(
          'bootstrap mutation gate (full >= $minScore%)',
          dartExe,
          <String>[
            'run',
            'tool/bootstrap_mutate.dart',
            for (final t in targets) ...<String>['--target', t],
            for (final t in tests) ...<String>['--test', t],
            '--min-score',
            minScore,
          ],
        )) {
          exitCode = 2;
          return;
        }
      }
  }

  stdout.writeln('[verify] ALL CHECKS PASSED ($stage)');
}

// Commands after formatting, analysis and fixture validation.
List<List<String>> verificationCommands(
  String stage,
  String since, {
  bool skipMutation = false,
}) {
  if (stage == 'ci-minimal') {
    return [
      ['dart', 'test', 'test/core', 'test/tool/local_verification_test.dart'],
    ];
  }
  return [
    ['dart', 'doc', '--dry-run'],
    ['dart', 'pub', 'publish', '--dry-run'],
    if (stage == 'full')
      ['dart', 'test']
    else
      ['dart', 'run', 'tool/run_tests.dart', '--workers', '4'],
    ['bash', 'tool/run_quint.sh'],
    if (!skipMutation)
      [
        'dart',
        'run',
        'bin/mutator.dart',
        '--since',
        since,
        '--fail-on-survived',
        '--max-workers',
        '4',
      ],
  ];
}

bool _formalAvailable() =>
    File(Platform.environment['QUINT_BIN'] ?? 'node_modules/.bin/quint')
        .existsSync() &&
    File(Platform.environment['QNTGEN_BIN'] ?? 'node_modules/.bin/qntgen')
        .existsSync() &&
    Process.runSync('bash', [
          '-c',
          'command -v node && java -version',
        ]).exitCode ==
        0;

bool _verifyGoldenFixtures() {
  const requiredFixtures = <String>[
    'test/fixtures/golden/plan.json',
    'test/fixtures/golden/cyrb53_vectors.json',
    'test/fixtures/golden/diff_vectors.json',
  ];
  stdout.writeln('[verify] Checking golden fixtures...');
  for (final path in requiredFixtures) {
    final file = File(path);
    if (!file.existsSync()) {
      stderr.writeln('[verify] Missing golden fixture: $path');
      return false;
    }
    try {
      jsonDecode(file.readAsStringSync());
    } on FormatException catch (e) {
      stderr.writeln('[verify] Invalid JSON in $path: $e');
      return false;
    }
  }
  stdout.writeln(
    '[verify] Golden fixtures OK (${requiredFixtures.length} files).',
  );
  return true;
}

Future<bool> _runStep(
  String label,
  String executable,
  List<String> arguments,
) async {
  stdout.writeln('[verify] ==> $label');
  final process = await Process.start(
    executable,
    arguments,
    mode: ProcessStartMode.inheritStdio,
  );
  final code = await process.exitCode;
  if (code != 0) {
    stderr.writeln('[verify] FAILED: $label (exit=$code)');
    return false;
  }
  return true;
}
