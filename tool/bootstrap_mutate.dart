// Lightweight deterministic AST-level Dart mutator used as a pre-self-hosting
// mutation gate during Waves 0-5. Runs each mutant in isolated shadow workspaces
// without modifying the repository working tree.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:args/args.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> arguments) async {
  exitCode = await runBootstrap(
    arguments,
    Directory.current.absolute.path,
    stdout,
    stderr,
  );
}

Future<int> runBootstrap(
  List<String> arguments,
  String rootDir,
  StringSink out,
  StringSink err,
) async {
  final parser = ArgParser()
    ..addMultiOption(
      'target',
      help: 'Target Dart source file(s) to mutate (repeatable or comma-separated).',
    )
    ..addMultiOption(
      'test',
      help: 'Test file(s) or directory(ies) to run per mutant.',
    )
    ..addOption(
      'min-score',
      defaultsTo: '90',
      help: 'Minimum required mutation kill percentage (0-100).',
    )
    ..addOption(
      'concurrency',
      abbr: 'j',
      defaultsTo: '${math.max(1, math.min(Platform.numberOfProcessors, 8))}',
      help: 'Number of parallel shadow-workspace workers.',
    )
    ..addOption(
      'timeout',
      defaultsTo: '30',
      help: 'Per-mutant test timeout in seconds.',
    )
    ..addFlag(
      'verbose',
      abbr: 'v',
      negatable: false,
      help: 'Print status for every mutant (not just survivors).',
    )
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Show usage.');

  late final ArgResults args;
  try {
    args = parser.parse(arguments);
  } on FormatException catch (e) {
    err.writeln('Error: ${e.message}');
    err.writeln(parser.usage);
    return 1;
  }

  if (args.flag('help')) {
    out.writeln(
      'Usage: dart run tool/bootstrap_mutate.dart --target <files> --test <tests> [--min-score 90]',
    );
    out.writeln(parser.usage);
    return 0;
  }

  final targets = _expandList(args.multiOption('target'))
      .map((String f) => _normalizeRelative(rootDir, f))
      .toList();
  final tests = _expandList(args.multiOption('test'))
      .map((String f) => _normalizeRelative(rootDir, f))
      .toList();
  final minScore = double.tryParse(args.option('min-score') ?? '');
  final concurrency = int.tryParse(args.option('concurrency') ?? '');
  final timeoutSec = int.tryParse(args.option('timeout') ?? '');
  final verbose = args.flag('verbose');

  if (targets.isEmpty || tests.isEmpty) {
    err.writeln('Error: both --target and --test are required.');
    err.writeln(parser.usage);
    return 1;
  }
  if (minScore == null ||
      !minScore.isFinite ||
      minScore < 0 ||
      minScore > 100) {
    err.writeln('Error: --min-score must be between 0 and 100.');
    return 1;
  }
  if (concurrency == null || concurrency < 1) {
    err.writeln('Error: --concurrency must be >= 1.');
    return 1;
  }
  if (timeoutSec == null || timeoutSec < 1) {
    err.writeln('Error: --timeout must be >= 1.');
    return 1;
  }

  for (final target in targets) {
    final file = File(p.join(rootDir, target));
    if (!p.isWithin(rootDir, file.path) ||
        (file.existsSync() &&
            !p.isWithin(
              Directory(rootDir).resolveSymbolicLinksSync(),
              file.resolveSymbolicLinksSync(),
            )) ||
        const {
          '.git',
          '.mutator',
          '.dart_tool',
        }.contains(p.split(target).first)) {
      err.writeln(
        'Error: target must be inside the project source tree: $target',
      );
      return 1;
    }
    if (!file.existsSync()) {
      err.writeln('Error: target file not found: $target');
      return 1;
    }
  }

  final dartExe = Platform.resolvedExecutable;

  // 1. Baseline check
  out.writeln('[bootstrap_mutate] Running baseline tests: ${tests.join(' ')}');
  final baseline = await _runDartTest(
    dartExe: dartExe,
    workingDirectory: rootDir,
    tests: tests,
    timeout: Duration(seconds: math.max(timeoutSec * 2, 60)),
  );
  if (baseline.timedOut || baseline.exitCode != 0) {
    err.writeln(
      '[bootstrap_mutate] Baseline tests failed (exit=${baseline.exitCode}, timedOut=${baseline.timedOut}).',
    );
    err.writeln('${baseline.output}\n${baseline.errors}');
    return 4;
  }

  // 2. Collect AST mutants deterministically
  final originals = <String, String>{};
  final mutants = <_BootstrapMutant>[];
  for (final target in targets) {
    final source = File(p.join(rootDir, target)).readAsStringSync();
    originals[target] = source;
    mutants.addAll(_discoverMutants(target, source));
  }

  out.writeln(
    '[bootstrap_mutate] Discovered ${mutants.length} mutant(s) across ${targets.length} file(s).',
  );
  if (mutants.isEmpty) {
    out.writeln(
      '[bootstrap_mutate] Score: 100.0% (0/0) >= ${minScore.toStringAsFixed(1)}%',
    );
    return 0;
  }

  // 3. Create isolated shadow workspaces and evaluate mutants in parallel
  final workerCount = math.min(concurrency, mutants.length);
  final shadows = <Directory>[];
  final outcomes = List<_MutantOutcome?>.filled(mutants.length, null);

  try {
    for (var w = 0; w < workerCount; w++) {
      shadows.add(createShadowWorkspace(rootDir, targets));
    }

    var nextIndex = 0;
    Future<void> runWorker(Directory shadowDir) async {
      while (true) {
        final index = nextIndex++;
        if (index >= mutants.length) {
          return;
        }
        final mutant = mutants[index];
        final original = originals[mutant.file]!;
        final mutated = original.replaceRange(
          mutant.start,
          mutant.end,
          mutant.replacement,
        );
        final shadowTarget = File(p.join(shadowDir.path, mutant.file));
        shadowTarget.writeAsStringSync(mutated);
        try {
          final run = await _runDartTest(
            dartExe: dartExe,
            workingDirectory: shadowDir.path,
            tests: tests,
            timeout: Duration(seconds: timeoutSec),
          );
          final status = _classify(run);
          outcomes[index] = _MutantOutcome(mutant: mutant, status: status);
          if (verbose) {
            out.writeln(
              '  [${status.name.padRight(12)}] ${mutant.file}:${mutant.line}:${mutant.column} '
              '(${mutant.mutator}) `${mutant.original}` -> `${mutant.replacement}`',
            );
          }
        } finally {
          shadowTarget.writeAsStringSync(original);
        }
      }
    }

    await Future.wait(<Future<void>>[
      for (final shadow in shadows) runWorker(shadow),
    ]);
  } finally {
    for (final shadow in shadows) {
      if (shadow.existsSync()) {
        try {
          shadow.deleteSync(recursive: true);
        } on FileSystemException {
          // Best-effort cleanup of temp shadow directory.
        }
      }
    }
  }

  // 4. Summarize and enforce minimum score gate
  var killed = 0;
  var timedOut = 0;
  var survived = 0;
  var compileErrors = 0;
  final survivors = <_BootstrapMutant>[];

  for (final outcome in outcomes.cast<_MutantOutcome>()) {
    switch (outcome.status) {
      case _OutcomeStatus.killed:
        killed++;
      case _OutcomeStatus.timeout:
        timedOut++;
      case _OutcomeStatus.survived:
        survived++;
        survivors.add(outcome.mutant);
      case _OutcomeStatus.compileError:
        compileErrors++;
    }
  }

  final detected = killed + timedOut;
  final scored = detected + survived;
  final score = scored == 0 ? 100.0 : (detected / scored) * 100.0;

  if (survivors.isNotEmpty) {
    out.writeln('[bootstrap_mutate] Surviving mutants (${survivors.length}):');
    for (final m in survivors) {
      out.writeln(
        '  SURVIVED ${m.file}:${m.line}:${m.column} [${m.mutator}] `${m.original}` -> `${m.replacement}`',
      );
    }
  }

  out.writeln(
    '[bootstrap_mutate] Summary: killed=$killed timeout=$timedOut survived=$survived '
    'compileError=$compileErrors | score=${score.toStringAsFixed(2)}% '
    '(min=${minScore.toStringAsFixed(2)}%)',
  );

  if (score < minScore) {
    err.writeln(
      '[bootstrap_mutate] FAILED: mutation score ${score.toStringAsFixed(2)}% '
      'is below minimum ${minScore.toStringAsFixed(2)}%.',
    );
    return 2;
  }
  return 0;
}

enum _OutcomeStatus { killed, timeout, survived, compileError }

final class _BootstrapMutant {
  const _BootstrapMutant({
    required this.file,
    required this.mutator,
    required this.start,
    required this.end,
    required this.line,
    required this.column,
    required this.original,
    required this.replacement,
  });

  final String file;
  final String mutator;
  final int start;
  final int end;
  final int line;
  final int column;
  final String original;
  final String replacement;
}

final class _MutantOutcome {
  const _MutantOutcome({required this.mutant, required this.status});

  final _BootstrapMutant mutant;
  final _OutcomeStatus status;
}

final class _TestRun {
  const _TestRun({
    required this.exitCode,
    required this.timedOut,
    required this.output,
    required this.errors,
  });

  final int exitCode;
  final bool timedOut;
  final String output;
  final String errors;
}

List<String> _expandList(List<String> values) {
  final out = <String>[];
  for (final value in values) {
    for (final part in value.split(',')) {
      final trimmed = part.trim();
      if (trimmed.isNotEmpty) {
        out.add(trimmed);
      }
    }
  }
  return out;
}

String _normalizeRelative(String rootDir, String inputPath) {
  final abs = p.isAbsolute(inputPath)
      ? p.normalize(inputPath)
      : p.normalize(p.join(rootDir, inputPath));
  return p.relative(abs, from: rootDir);
}

List<_BootstrapMutant> _discoverMutants(String file, String source) {
  final parsed = parseString(content: source, throwIfDiagnostics: false);
  final collector = _MutantCollector(
    file: file,
    source: source,
    unit: parsed.unit,
  );
  parsed.unit.accept(collector);

  final valid = <_BootstrapMutant>[];
  for (final candidate in collector.mutants) {
    final mutated = source.replaceRange(
      candidate.start,
      candidate.end,
      candidate.replacement,
    );
    if (mutated == source) {
      continue;
    }
    final check = parseString(content: mutated, throwIfDiagnostics: false);
    if (check.errors.isEmpty) {
      valid.add(candidate);
    }
  }
  valid.sort((a, b) {
    final cmpOffset = a.start.compareTo(b.start);
    if (cmpOffset != 0) {
      return cmpOffset;
    }
    return a.replacement.compareTo(b.replacement);
  });
  return valid;
}

final class _MutantCollector extends RecursiveAstVisitor<void> {
  _MutantCollector({
    required this.file,
    required this.source,
    required this.unit,
  });

  final String file;
  final String source;
  final CompilationUnit unit;
  final List<_BootstrapMutant> mutants = <_BootstrapMutant>[];

  @override
  void visitImportDirective(ImportDirective node) {}

  @override
  void visitExportDirective(ExportDirective node) {}

  @override
  void visitPartDirective(PartDirective node) {}

  @override
  void visitPartOfDirective(PartOfDirective node) {}

  @override
  void visitAnnotation(Annotation node) {}

  @override
  void visitBinaryExpression(BinaryExpression node) {
    final op = node.operator;
    final opType = op.type;
    final replacements = switch (opType) {
      TokenType.PLUS =>
        _isStringy(node.leftOperand) || _isStringy(node.rightOperand)
            ? const <String>[]
            : const <String>['-'],
      TokenType.MINUS => const <String>['+'],
      TokenType.STAR => const <String>['/'],
      TokenType.SLASH => const <String>['*'],
      TokenType.PERCENT => const <String>['*'],
      TokenType.EQ_EQ => const <String>['!='],
      TokenType.BANG_EQ => const <String>['=='],
      TokenType.LT => const <String>['<='],
      TokenType.LT_EQ => const <String>['<'],
      TokenType.GT => const <String>['>='],
      TokenType.GT_EQ => const <String>['>'],
      TokenType.AMPERSAND_AMPERSAND => const <String>['||'],
      TokenType.BAR_BAR => const <String>['&&'],
      _ => const <String>[],
    };

    final mutator = switch (opType) {
      TokenType.PLUS ||
      TokenType.MINUS ||
      TokenType.STAR ||
      TokenType.SLASH ||
      TokenType.PERCENT => 'ArithmeticOperator',
      TokenType.EQ_EQ ||
      TokenType.BANG_EQ ||
      TokenType.LT ||
      TokenType.LT_EQ ||
      TokenType.GT ||
      TokenType.GT_EQ => 'EqualityOperator',
      TokenType.AMPERSAND_AMPERSAND || TokenType.BAR_BAR => 'LogicalOperator',
      _ => '',
    };

    for (final repl in replacements) {
      _add(mutator, op.offset, op.end, op.lexeme, repl);
    }
    super.visitBinaryExpression(node);
  }

  @override
  void visitBooleanLiteral(BooleanLiteral node) {
    final repl = node.value ? 'false' : 'true';
    _add('BooleanLiteral', node.offset, node.end, node.literal.lexeme, repl);
    super.visitBooleanLiteral(node);
  }

  @override
  void visitPrefixExpression(PrefixExpression node) {
    if (node.operator.type == TokenType.BANG) {
      final orig = source.substring(node.offset, node.end);
      final operand = source.substring(node.operand.offset, node.operand.end);
      _add('BooleanLiteral', node.offset, node.end, orig, operand);
    }
    super.visitPrefixExpression(node);
  }

  void _add(
    String mutator,
    int start,
    int end,
    String original,
    String replacement,
  ) {
    final loc = unit.lineInfo.getLocation(start);
    mutants.add(
      _BootstrapMutant(
        file: file,
        mutator: mutator,
        start: start,
        end: end,
        line: loc.lineNumber,
        column: loc.columnNumber - 1,
        original: original,
        replacement: replacement,
      ),
    );
  }

  bool _isStringy(Expression expr) =>
      expr is StringLiteral || expr is AdjacentStrings;
}

Directory createShadowWorkspace(String rootDir, List<String> targets) {
  final shadow = Directory.systemTemp.createTempSync('mutator_bootstrap_');
  // Create writable paths before introducing any links into the shadow.
  for (final target in targets) {
    final destination = File(p.join(shadow.path, target));
    if (!p.isWithin(shadow.path, destination.path)) {
      throw ArgumentError.value(target, 'target', 'outside workspace');
    }
    destination.parent.createSync(recursive: true);
    File(p.join(rootDir, target)).copySync(destination.path);
  }
  _linkShadowInputs(Directory(rootDir), shadow, topLevel: true);

  // Rewrite `.dart_tool/package_config.json` so this package points to shadowDir.
  final srcPkgCfgFile = File(
    p.join(rootDir, '.dart_tool', 'package_config.json'),
  );
  if (!srcPkgCfgFile.existsSync()) {
    throw StateError(
      'Missing .dart_tool/package_config.json. Run `dart pub get` first.',
    );
  }
  final srcDartToolUri = Uri.directory(p.join(rootDir, '.dart_tool'));
  final rootUri = Uri.directory(rootDir);
  final rawConfig =
      jsonDecode(srcPkgCfgFile.readAsStringSync()) as Map<String, Object?>;
  final packages = (rawConfig['packages']! as List<Object?>)
      .cast<Map<String, Object?>>();

  final rewrittenPackages = <Map<String, Object?>>[];
  for (final pkg in packages) {
    final copy = Map<String, Object?>.of(pkg);
    final rawRootUri = pkg['rootUri']! as String;
    final resolved = srcDartToolUri.resolve(rawRootUri);
    if (resolved == rootUri || rawRootUri == '../') {
      copy['rootUri'] = '../';
    } else if (!rawRootUri.startsWith('file://')) {
      copy['rootUri'] = resolved.toString();
    }
    rewrittenPackages.add(copy);
  }

  final dstDartTool = Directory(p.join(shadow.path, '.dart_tool'))
    ..createSync(recursive: true);
  for (final name in const <String>[
    'hooks_runner',
    'native_assets.yaml',
    'package_graph.json',
  ]) {
    final srcPath = p.join(rootDir, '.dart_tool', name);
    if (FileSystemEntity.typeSync(srcPath) != FileSystemEntityType.notFound) {
      Link(p.join(dstDartTool.path, name)).createSync(srcPath);
    }
  }
  final rewrittenConfig = Map<String, Object?>.of(rawConfig)
    ..['packages'] = rewrittenPackages;
  File(p.join(dstDartTool.path, 'package_config.json')).writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert(rewrittenConfig),
  );

  return shadow;
}

void _linkShadowInputs(
  Directory source,
  Directory shadow, {
  bool topLevel = false,
}) {
  for (final entry in source.listSync(followLinks: false)) {
    final name = p.basename(entry.path);
    if (topLevel && const {'.git', '.dart_tool', '.mutator'}.contains(name)) {
      continue;
    }
    final destination = p.join(shadow.path, name);
    final type = FileSystemEntity.typeSync(destination, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      _linkShadowInputs(Directory(entry.path), Directory(destination));
    } else if (type == FileSystemEntityType.notFound) {
      Link(destination).createSync(entry.path);
    }
  }
}

Future<_TestRun> _runDartTest({
  required String dartExe,
  required String workingDirectory,
  required List<String> tests,
  required Duration timeout,
}) async {
  final process = await Process.start(dartExe, <String>[
    'test',
    '--fail-fast',
    '--reporter=json',
    ...tests,
  ], workingDirectory: workingDirectory);
  final output = process.stdout.transform(utf8.decoder).join();
  final errors = process.stderr.transform(utf8.decoder).join();

  var timedOut = false;
  final timer = Timer(timeout, () {
    timedOut = true;
    process.kill(ProcessSignal.sigkill);
  });

  final code = await process.exitCode;
  timer.cancel();
  final streams = await Future.wait([output, errors]);

  return _TestRun(
    exitCode: code,
    timedOut: timedOut,
    output: streams.first,
    errors: streams.last,
  );
}

_OutcomeStatus _classify(_TestRun run) {
  if (run.timedOut) {
    return _OutcomeStatus.timeout;
  }
  if (run.exitCode == 0) {
    return _OutcomeStatus.survived;
  }
  final loadingTests = <int>{};
  var failedTest = false;
  for (final line in const LineSplitter().convert(run.output)) {
    if (!line.startsWith('{')) continue;
    Object? event;
    try {
      event = jsonDecode(line);
    } on FormatException {
      continue;
    }
    if (event
        case {
          'type': 'testStart',
          'test': {
            'id': final int id,
            'groupIDs': [],
            'name': final String name,
          },
        }
        when name.startsWith('loading ')) {
      loadingTests.add(id);
    }
    if (event case {
      'type': 'testDone',
      'testID': final int id,
      'result': 'failure' || 'error',
    }) {
      if (loadingTests.contains(id)) return _OutcomeStatus.compileError;
      failedTest = true;
    }
  }
  if (failedTest) return _OutcomeStatus.killed;
  throw StateError(
    'Test runner failed without a test verdict: ${run.output}\n${run.errors}',
  );
}
