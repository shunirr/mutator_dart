// External adapter session speaking the versioned `protocol: 1` JSON
// stdin/stdout exchange ported from `crates/mutator-adapter`.
//
// Each operation starts one adapter process in the project root, writes one
// JSON frame to stdin, reads one JSON frame from stdout, and rejects anything
// that does not match the requested protocol, operation, inventory, or ID set.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/hash.dart';
import '../core/paths.dart';
import '../core/runner_contract.dart';
import '../core/types.dart';
import 'process_guard.dart';

/// Protocol version spoken by every external adapter frame.
const int adapterProtocolVersion = 1;

/// The five operations defined by protocol v1.
const List<String> adapterOperations = <String>[
  'describe',
  'fingerprint',
  'discover',
  'baseline',
  'execute',
];

/// Error raised for malformed adapter frames, failed processes, or invalid
/// batches. No invalid outcome is ever turned into a verdict.
final class ExternalAdapterException implements Exception {
  const ExternalAdapterException(this.message, {this.op});

  final String message;
  final String? op;

  @override
  String toString() => op == null
      ? 'ExternalAdapterException: $message'
      : 'ExternalAdapterException($op): $message';
}

/// Adapter metadata returned by the `describe` operation.
final class AdapterDescription {
  const AdapterDescription({
    required this.name,
    required this.extension,
    required this.globalPaths,
    this.baselineBeforeDiscovery = false,
    this.prefetchDiscovery = false,
  });

  final String name;
  final String extension;
  final List<String> globalPaths;
  final bool baselineBeforeDiscovery;
  final bool prefetchDiscovery;

  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'extension': extension,
    'globalPaths': globalPaths,
    if (baselineBeforeDiscovery) 'baselineBeforeDiscovery': true,
    if (prefetchDiscovery) 'prefetchDiscovery': true,
  };

  @override
  String toString() => 'AdapterDescription(name: $name, extension: $extension)';
}

/// A discovered mutation site with one-based inclusive line bounds.
final class AdapterSite {
  const AdapterSite({
    required this.id,
    required this.file,
    required this.line,
    required this.end,
    required this.scopeStart,
    required this.scopeEnd,
    required this.operator,
  });

  final String id;
  final String file;
  final int line;
  final int end;
  final int scopeStart;
  final int scopeEnd;
  final String operator;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'file': file,
    'line': line,
    'end': end,
    'scope': <int>[scopeStart, scopeEnd],
    'operator': operator,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AdapterSite &&
          other.id == id &&
          other.file == file &&
          other.line == line &&
          other.end == end &&
          other.scopeStart == scopeStart &&
          other.scopeEnd == scopeEnd &&
          other.operator == operator;

  @override
  int get hashCode =>
      Object.hash(id, file, line, end, scopeStart, scopeEnd, operator);

  @override
  String toString() =>
      'AdapterSite(id: $id, file: $file, line: $line, end: $end)';
}

/// One discovery record, optionally carrying per-test coverage evidence.
final class AdapterDiscoveryRecord {
  AdapterDiscoveryRecord({required this.site, List<String>? coveredBy})
    : coveredBy = coveredBy == null
          ? null
          : List<String>.unmodifiable(coveredBy);

  final AdapterSite site;
  final List<String>? coveredBy;

  @override
  String toString() => 'AdapterDiscoveryRecord(site: ${site.id})';
}

/// Execution outcomes defined by protocol v1.
enum AdapterOutcome {
  caughtMutant('CaughtMutant'),
  missedMutant('MissedMutant'),
  unviable('Unviable'),
  timeout('Timeout');

  const AdapterOutcome(this.wireName);

  final String wireName;

  static AdapterOutcome parse(String value) {
    for (final outcome in values) {
      if (outcome.wireName == value) {
        return outcome;
      }
    }
    throw ExternalAdapterException('invalid mutation outcome: $value');
  }
}

/// Decodes stdout and validates the `protocol: 1` response envelope.
Map<String, Object?> parseAdapterResponse(
  String stdout, {
  required String expectedOp,
}) {
  if (expectedOp.isEmpty) {
    throw const ExternalAdapterException('missing expected operation');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(stdout);
  } on FormatException catch (error) {
    throw ExternalAdapterException(
      'invalid $expectedOp response: ${error.message}',
      op: expectedOp,
    );
  }
  return validateAdapterFrame(decoded, expectedOp: expectedOp);
}

/// Validates a decoded response frame for [expectedOp].
Map<String, Object?> validateAdapterFrame(
  Object? decoded, {
  required String expectedOp,
}) {
  if (decoded is! Map<String, Object?>) {
    if (decoded is Map) {
      return validateAdapterFrame(
        Map<String, Object?>.from(decoded),
        expectedOp: expectedOp,
      );
    }
    throw ExternalAdapterException(
      'invalid $expectedOp response: expected a JSON object',
      op: expectedOp,
    );
  }
  final protocol = decoded['protocol'];
  if (protocol is! int || protocol != adapterProtocolVersion) {
    throw ExternalAdapterException(
      'unsupported adapter protocol: $protocol',
      op: expectedOp,
    );
  }
  final op = decoded['op'];
  if (op is! String || op != expectedOp) {
    throw ExternalAdapterException(
      'unexpected adapter operation: $op',
      op: expectedOp,
    );
  }
  return decoded;
}

bool isValidAdapterName(String name) {
  if (name.isEmpty || name.length > 80) {
    return false;
  }
  for (final unit in name.codeUnits) {
    final allowed =
        (unit >= 0x30 && unit <= 0x39) ||
        (unit >= 0x41 && unit <= 0x5a) ||
        (unit >= 0x61 && unit <= 0x7a) ||
        unit == 0x2d ||
        unit == 0x5f;
    if (!allowed) {
      return false;
    }
  }
  return true;
}

bool isValidAdapterExtension(String extension) {
  if (!extension.startsWith('.') || extension.length <= 1) {
    return false;
  }
  return !extension.contains('/') && !extension.contains('\\');
}

bool isValidProjectRelativePath(String path) {
  if (path.isEmpty || path.startsWith('/') || path.contains('\\')) {
    return false;
  }
  final trimmed = path.endsWith('/')
      ? path.substring(0, path.length - 1)
      : path;
  if (trimmed.isEmpty) {
    return false;
  }
  return trimmed
      .split('/')
      .every((String part) => part.isNotEmpty && part != '.' && part != '..');
}

/// Parses and validates the `describe` response payload.
AdapterDescription parseAdapterDescription(Object? frame) {
  final map = _requireObject(frame, 'describe response');
  final rawName = map['name'];
  if (rawName is! String || !isValidAdapterName(rawName)) {
    throw const ExternalAdapterException('invalid adapter name');
  }
  final rawExtension = map['extension'];
  if (rawExtension is! String || !isValidAdapterExtension(rawExtension)) {
    throw const ExternalAdapterException('invalid adapter extension');
  }
  final rawPaths = map['globalPaths'];
  if (rawPaths is! List) {
    throw const ExternalAdapterException('invalid adapter globalPaths');
  }
  final globalPaths = <String>[];
  for (final entry in rawPaths) {
    if (entry is! String || !isValidProjectRelativePath(entry)) {
      throw ExternalAdapterException('invalid adapter global path: $entry');
    }
    globalPaths.add(entry);
  }
  final baselineBeforeDiscovery = _optionalBool(map, 'baselineBeforeDiscovery');
  final prefetchDiscovery = _optionalBool(map, 'prefetchDiscovery');
  return AdapterDescription(
    name: rawName,
    extension: rawExtension,
    globalPaths: List<String>.unmodifiable(globalPaths),
    baselineBeforeDiscovery: baselineBeforeDiscovery,
    prefetchDiscovery: prefetchDiscovery,
  );
}

/// Parses and validates the `fingerprint` response payload.
String parseAdapterFingerprint(Object? frame) {
  final map = _requireObject(frame, 'fingerprint response');
  final stamp = map['stamp'];
  if (stamp is! String || stamp.trim().isEmpty) {
    throw const ExternalAdapterException('empty adapter fingerprint');
  }
  return stamp;
}

/// Parses and validates the `baseline` response payload.
bool parseAdapterBaseline(Object? frame) {
  final map = _requireObject(frame, 'baseline response');
  final passed = map['passed'];
  if (passed is! bool) {
    throw const ExternalAdapterException('invalid baseline passed value');
  }
  return passed;
}

/// Number of logical lines in [source], matching Rust `str::lines().count()`.
int countSourceLines(String source) {
  if (source.isEmpty) {
    return 0;
  }
  var lines = 0;
  var start = 0;
  while (start < source.length) {
    final newline = source.indexOf('\n', start);
    if (newline < 0) {
      lines++;
      break;
    }
    lines++;
    start = newline + 1;
  }
  return lines;
}

/// Parses one site from [json], validating identity, path, operator, and
/// one-based inclusive line bounds. When [fileLines] is given, the enclosing
/// scope must fit inside the source file.
AdapterSite parseAdapterSite(
  Object? json, {
  String? extension,
  Map<String, int>? fileLines,
}) {
  final map = _requireObject(json, 'mutation site');
  final id = map['id'];
  if (id is! String || id.isEmpty) {
    throw const ExternalAdapterException('empty mutation id');
  }
  final file = map['file'];
  if (file is! String || !isValidProjectRelativePath(file)) {
    throw ExternalAdapterException('invalid source path: ${map['file']}');
  }
  if (extension != null && !file.endsWith(extension)) {
    throw ExternalAdapterException('invalid source path: $file');
  }
  final operator = map['operator'];
  if (operator is! String || operator.isEmpty) {
    throw ExternalAdapterException('missing mutation operator for $id');
  }
  final line = _requirePositiveInt(map['line'], 'line', id);
  final end = _requirePositiveInt(map['end'], 'end', id);
  final scope = map['scope'];
  if (scope is! List || scope.length != 2) {
    throw ExternalAdapterException('invalid mutation scope for $id');
  }
  final scopeStart = _requirePositiveInt(scope[0], 'scope', id);
  final scopeEnd = _requirePositiveInt(scope[1], 'scope', id);
  if (line < scopeStart || end < line || scopeEnd < end) {
    throw ExternalAdapterException('invalid mutation location for $id');
  }
  if (fileLines != null) {
    final lines = fileLines[file];
    if (lines == null || scopeEnd > lines) {
      throw ExternalAdapterException('mutation scope outside $file');
    }
  }
  return AdapterSite(
    id: id,
    file: file,
    line: line,
    end: end,
    scopeStart: scopeStart,
    scopeEnd: scopeEnd,
    operator: operator,
  );
}

/// Parses one discovery record, rejecting execution results and invalid
/// coverage evidence.
AdapterDiscoveryRecord parseDiscoveryRecord(
  Object? json, {
  required AdapterDescription description,
  Map<String, int>? fileLines,
}) {
  final map = _requireObject(json, 'discovery record');
  if (map['outcome'] != null) {
    throw const ExternalAdapterException(
      'discovery returned an execution result',
    );
  }
  final site = parseAdapterSite(
    map,
    extension: description.extension,
    fileLines: fileLines,
  );
  final rawCovered = map['coveredBy'];
  List<String>? coveredBy;
  if (rawCovered != null) {
    if (rawCovered is! List) {
      throw const ExternalAdapterException('invalid coveredBy list');
    }
    coveredBy = <String>[];
    for (final entry in rawCovered) {
      if (entry is! String || entry.isEmpty) {
        throw const ExternalAdapterException('invalid coveredBy test id');
      }
      coveredBy.add(entry);
    }
  }
  return AdapterDiscoveryRecord(site: site, coveredBy: coveredBy);
}

/// Parses all discovery records and rejects duplicate mutation IDs.
List<AdapterDiscoveryRecord> parseDiscoveryRecords(
  Object? json, {
  required AdapterDescription description,
  Map<String, int>? fileLines,
}) {
  if (json is! List) {
    throw const ExternalAdapterException('invalid discovery records');
  }
  final seen = <String>{};
  final records = <AdapterDiscoveryRecord>[];
  for (final entry in json) {
    final record = parseDiscoveryRecord(
      entry,
      description: description,
      fileLines: fileLines,
    );
    if (!seen.add(record.site.id)) {
      throw ExternalAdapterException(
        'duplicate mutation id: ${record.site.id}',
      );
    }
    records.add(record);
  }
  return records;
}

/// Validates execution records against the discovered inventory and the exact
/// requested IDs. Returns the outcome for each requested ID.
Map<String, AdapterOutcome> verifyExecutionRecords({
  required List<AdapterSite> inventory,
  required List<String> requestedIds,
  required Object? recordsJson,
  String? extension,
}) {
  final sitesById = <String, AdapterSite>{};
  for (final site in inventory) {
    if (sitesById.containsKey(site.id)) {
      throw ExternalAdapterException(
        'duplicate inventory mutation id: ${site.id}',
      );
    }
    sitesById[site.id] = site;
  }
  final requested = <String>{};
  for (final id in requestedIds) {
    if (id.isEmpty || !requested.add(id)) {
      throw ExternalAdapterException('invalid requested mutation id: $id');
    }
    if (!sitesById.containsKey(id)) {
      throw ExternalAdapterException('unknown requested mutation: $id');
    }
  }
  if (recordsJson is! List) {
    throw const ExternalAdapterException('invalid execution records');
  }
  final found = <String, AdapterOutcome>{};
  for (final entry in recordsJson) {
    final map = _requireObject(entry, 'execution record');
    if (map['coveredBy'] != null) {
      throw const ExternalAdapterException(
        'coverage is only valid during discovery',
      );
    }
    final site = parseAdapterSite(map, extension: extension);
    final expected = sitesById[site.id];
    if (expected == null || expected != site) {
      throw ExternalAdapterException(
        'unexpected or changed mutation ${site.id}',
      );
    }
    if (!requested.contains(site.id)) {
      throw ExternalAdapterException('unexpected mutation ${site.id}');
    }
    final rawOutcome = map['outcome'];
    if (rawOutcome is! String) {
      throw ExternalAdapterException('missing mutation outcome for ${site.id}');
    }
    final outcome = AdapterOutcome.parse(rawOutcome);
    if (found.containsKey(site.id)) {
      throw ExternalAdapterException('duplicate mutation outcome: ${site.id}');
    }
    found[site.id] = outcome;
  }
  for (final id in requestedIds) {
    if (!found.containsKey(id)) {
      throw ExternalAdapterException('missing mutation $id');
    }
  }
  if (found.length != requestedIds.length) {
    throw const ExternalAdapterException('incomplete mutation batch');
  }
  return <String, AdapterOutcome>{
    for (final id in requestedIds) id: found[id]!,
  };
}

/// [Session] backed by an external protocol `1` adapter subprocess.
final class ExternalAdapterSession implements Session {
  ExternalAdapterSession({
    required String rootDir,
    required List<String> command,
    int jobs = 1,
    String? workDir,
    Map<String, String>? environment,
  }) : _rootDir = p.normalize(p.absolute(rootDir)),
       _command = List<String>.unmodifiable(command),
       _jobs = jobs,
       _environment = environment == null
           ? null
           : Map<String, String>.unmodifiable(environment),
       _ownsWorkDir = workDir == null {
    if (_command.isEmpty) {
      throw ArgumentError.value(command, 'command', 'must not be empty');
    }
    if (jobs < 1) {
      throw ArgumentError.value(jobs, 'jobs', 'must be at least 1');
    }
    _workDir = workDir == null
        ? Directory.systemTemp.createTempSync('mutator_external_').path
        : p.normalize(p.absolute(workDir));
    if (!_ownsWorkDir) {
      Directory(_workDir).createSync(recursive: true);
    }
  }

  /// Creates a session, performs the `describe`, `fingerprint`, and `discover`
  /// exchanges, and validates the discovered inventory.
  static Future<ExternalAdapterSession> connect({
    required String rootDir,
    required List<String> command,
    int jobs = 1,
    String? workDir,
    Map<String, String>? environment,
  }) async {
    final session = ExternalAdapterSession(
      rootDir: rootDir,
      command: command,
      jobs: jobs,
      workDir: workDir,
      environment: environment,
    );
    await session.initialize();
    return session;
  }

  final String _rootDir;
  final List<String> _command;
  final int _jobs;
  final Map<String, String>? _environment;
  final bool _ownsWorkDir;
  late final String _workDir;

  AdapterDescription? _description;
  String? _fingerprint;
  List<AdapterSite> _sites = const <AdapterSite>[];
  List<Mutant> _mutants = const <Mutant>[];
  Map<String, AdapterSite> _sitesById = const <String, AdapterSite>{};
  final _activeProcesses = <void Function()>{};
  bool _initialized = false;
  bool _closed = false;

  AdapterDescription? get description => _description;
  String? get fingerprint => _fingerprint;
  bool get isInitialized => _initialized;
  String get workDir => _workDir;

  /// Runs the initial `describe` / `fingerprint` / `discover` exchanges.
  Future<void> initialize() async {
    if (_closed) {
      throw StateError('ExternalAdapterSession is closed');
    }
    if (_initialized) {
      return;
    }
    try {
      final described = await _request('describe', const <String, Object?>{});
      final description = parseAdapterDescription(described);
      final fingerprinted = await _request(
        'fingerprint',
        const <String, Object?>{},
      );
      final stamp = parseAdapterFingerprint(fingerprinted);
      final discovered = await _request('discover', <String, Object?>{
        'workDir': _workDir,
        'jobs': _jobs,
      });
      final rawRecords = discovered['records'];
      final records = parseDiscoveryRecords(
        rawRecords,
        description: description,
      );
      final fileLines = <String, int>{};
      for (final record in records) {
        final file = record.site.file;
        if (!fileLines.containsKey(file)) {
          fileLines[file] = _readLineCount(file);
        }
        final lineCount = fileLines[file]!;
        if (record.site.scopeEnd > lineCount) {
          throw ExternalAdapterException(
            'mutation scope outside $file',
            op: 'discover',
          );
        }
      }
      _description = description;
      _fingerprint = stamp;
      _sites = List<AdapterSite>.unmodifiable(
        records.map((AdapterDiscoveryRecord record) => record.site),
      );
      _sitesById = Map<String, AdapterSite>.unmodifiable(<String, AdapterSite>{
        for (final site in _sites) site.id: site,
      });
      _mutants = List<Mutant>.unmodifiable(_sites.map(_mutantOf));
      _records = List<AdapterDiscoveryRecord>.unmodifiable(records);
      _initialized = true;
    } catch (_) {
      await close();
      rethrow;
    }
  }

  List<AdapterDiscoveryRecord> _records = const <AdapterDiscoveryRecord>[];

  int _readLineCount(String relativeFile) {
    if (!isValidProjectRelativePath(relativeFile)) {
      throw ExternalAdapterException('invalid source path: $relativeFile');
    }
    final resolvedRoot = Directory(_rootDir).resolveSymbolicLinksSync();
    final candidate = File(p.join(_rootDir, relativeFile));
    if (!candidate.existsSync()) {
      throw ExternalAdapterException(
        'source outside workspace or missing: $relativeFile',
        op: 'discover',
      );
    }
    final resolved = candidate.resolveSymbolicLinksSync();
    final expected = p.normalize(
      p.join(resolvedRoot, relativeFile.replaceAll('/', p.separator)),
    );
    if (resolved != expected) {
      throw ExternalAdapterException(
        'source outside workspace or symlinked: $relativeFile',
        op: 'discover',
      );
    }
    try {
      return countSourceLines(candidate.readAsStringSync());
    } on FileSystemException catch (error) {
      throw ExternalAdapterException(
        'cannot read source $relativeFile: ${error.message}',
        op: 'discover',
      );
    }
  }

  Mutant _mutantOf(AdapterSite site) {
    final scopeId = '${site.file}:${site.scopeStart}-${site.scopeEnd}';
    final scope = Scope(
      id: scopeId,
      hash: cyrb53('$scopeId\u0000${site.operator}'),
      range: const Range(start: 0, end: 0),
      location: Location(
        start: Position(line: site.scopeStart, column: 0),
        end: Position(line: site.scopeEnd, column: 0),
      ),
    );
    return Mutant(
      key: site.id,
      file: site.file,
      mutator: site.operator,
      range: const Range(start: 0, end: 0),
      location: Location(
        start: Position(line: site.line, column: 0),
        end: Position(line: site.end, column: 0),
      ),
      original: '',
      replacement: '',
      scope: scope,
    );
  }

  Future<Map<String, Object?>> _request(
    String op,
    Map<String, Object?> payload, {
    double? timeoutMs,
  }) async {
    if (_closed) {
      throw StateError('ExternalAdapterSession is closed');
    }
    final frame = <String, Object?>{
      'protocol': adapterProtocolVersion,
      'op': op,
      ...payload,
    };
    final GuardedProcess guard;
    try {
      guard = await GuardedProcess.start(
        _command.first,
        _command.sublist(1),
        workingDirectory: _rootDir,
        environment: _environment,
      );
    } on ProcessException catch (error) {
      throw ExternalAdapterException(
        'starting adapter for $op failed: ${error.message}',
        op: op,
      );
    }
    final process = guard.process;
    final interrupted = Completer<void>();
    void stop() {
      guard.killTree();
      if (!interrupted.isCompleted) interrupted.complete();
    }

    final stdoutText = StringBuffer();
    final stderrText = StringBuffer();
    final output = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(stdoutText.write);
    final errors = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(stderrText.write);
    final drained = Future.wait<void>([
      output.asFuture<void>(),
      errors.asFuture<void>(),
    ]);
    _activeProcesses.add(stop);
    if (_closed) stop();
    final timer = timeoutMs != null && timeoutMs.isFinite && timeoutMs > 0
        ? Timer(Duration(milliseconds: timeoutMs.ceil()), stop)
        : null;
    Future<int> exchange() async {
      try {
        process.stdin.write(jsonEncode(frame));
        await process.stdin.close();
      } on Object {
        // Early termination is reported by the process exit status.
      }
      final code = await process.exitCode;
      await drained.timeout(
        const Duration(seconds: 2),
        onTimeout: () => throw ExternalAdapterException(
          'adapter output did not close',
          op: op,
        ),
      );
      return code;
    }

    late final int exitCode;
    try {
      final code = await Future.any<int?>([
        exchange(),
        interrupted.future.then((_) => null),
      ]);
      if (code == null) throw const _AdapterTimeoutException();
      exitCode = code;
    } finally {
      timer?.cancel();
      _activeProcesses.remove(stop);
      unawaited(output.cancel());
      unawaited(errors.cancel());
    }
    if (exitCode != 0) {
      final detail = stderrText.toString().trim();
      throw ExternalAdapterException(
        'adapter $op failed ($exitCode)${detail.isEmpty ? '' : ': $detail'}',
        op: op,
      );
    }
    return parseAdapterResponse(stdoutText.toString(), expectedOp: op);
  }

  @override
  List<Mutant> mutants() {
    if (!_initialized) {
      throw StateError('ExternalAdapterSession is not initialized');
    }
    return _mutants;
  }

  @override
  Future<List<String>> testFiles() async => const <String>[];

  @override
  Future<List<String>?> relatedTestFiles(List<String> sources) async => null;

  @override
  bool excludesTestFile(String file) => false;

  @override
  List<String> configFiles() {
    final description = _description;
    if (description == null) {
      return const <String>[];
    }
    return <String>[
      for (final path in description.globalPaths)
        p.normalize(
          p.join(
            _rootDir,
            path.endsWith('/') ? path.substring(0, path.length - 1) : path,
          ),
        ),
    ];
  }

  @override
  Future<DryRunResult> dryRun([List<String>? files]) async {
    if (!_initialized) {
      throw StateError('ExternalAdapterSession is not initialized');
    }
    final baselineFrame = await _request('baseline', <String, Object?>{
      'workDir': _workDir,
      'jobs': _jobs,
    });
    final passed = parseAdapterBaseline(baselineFrame);
    if (!passed) {
      return DryRunResult(
        tests: const <TestInfo>[],
        coverage: const <String, List<String>>{},
        staticKeys: const <String>{},
        failed: const <String>['baseline'],
        failures: const <String, String>{'baseline': 'original tests failed'},
        hits: const <String, int>{},
        index: const <String, TestLocation>{},
        staticByFile: const <String, Set<String>>{},
        deps: const <String, List<String>>{},
      );
    }
    final coverage = <String, List<String>>{};
    final testIds = <String>[];
    final seenTests = <String>{};
    for (final record in _records) {
      for (final testId in record.coveredBy ?? const <String>[]) {
        if (seenTests.add(testId)) {
          testIds.add(testId);
        }
        (coverage[testId] ??= <String>[]).add(record.site.id);
      }
    }
    final tests = <TestInfo>[
      for (final testId in testIds)
        TestInfo(
          id: testId,
          fingerprint: cyrb53('$testId\u0000$_fingerprint'),
          durationMs: 0,
        ),
    ];
    final index = <String, TestLocation>{
      for (final testId in testIds)
        testId: TestLocation(moduleId: _rootDir, taskId: testId),
    };
    return DryRunResult(
      tests: tests,
      coverage: coverage,
      staticKeys: const <String>{},
      failed: const <String>[],
      hits: const <String, int>{},
      index: index,
      staticByFile: const <String, Set<String>>{},
      deps: const <String, List<String>>{},
    );
  }

  @override
  Future<MutantRunResult> runMutant(
    String key,
    List<String> testIds,
    RunMutantOptions options,
  ) async {
    if (!_initialized) {
      throw StateError('ExternalAdapterSession is not initialized');
    }
    if (!_sitesById.containsKey(key)) {
      throw ExternalAdapterException(
        'unknown mutation id: $key',
        op: 'execute',
      );
    }
    final stopwatch = Stopwatch()..start();
    final Map<String, Object?> frame;
    try {
      frame = await _request('execute', <String, Object?>{
        'workDir': _workDir,
        'jobs': _jobs,
        'ids': <String>[key],
        'inventory': <Map<String, Object?>>[
          for (final site in _sites) site.toJson(),
        ],
      }, timeoutMs: options.timeoutMs);
    } on _AdapterTimeoutException {
      return MutantRunResult(
        status: MutantStatus.timeout,
        killedBy: const <String>[],
        durationMs: stopwatch.elapsedMicroseconds / 1000.0,
        timeoutCause: TimeoutCause.time,
      );
    }
    final outcomes = verifyExecutionRecords(
      inventory: _sites,
      requestedIds: <String>[key],
      recordsJson: frame['records'],
      extension: _description!.extension,
    );
    final durationMs = stopwatch.elapsedMicroseconds / 1000.0;
    final outcome = outcomes[key]!;
    switch (outcome) {
      case AdapterOutcome.caughtMutant:
        return MutantRunResult(
          status: MutantStatus.killed,
          killedBy: const <String>[],
          durationMs: durationMs,
        );
      case AdapterOutcome.missedMutant:
        return MutantRunResult(
          status: MutantStatus.survived,
          killedBy: const <String>[],
          durationMs: durationMs,
        );
      case AdapterOutcome.unviable:
        return MutantRunResult(
          status: MutantStatus.runtimeError,
          killedBy: const <String>[],
          durationMs: durationMs,
          reason: 'unviable',
        );
      case AdapterOutcome.timeout:
        return MutantRunResult(
          status: MutantStatus.timeout,
          killedBy: const <String>[],
          durationMs: durationMs,
          timeoutCause: TimeoutCause.time,
        );
    }
  }

  @override
  void useTestIndex(Map<String, TestLocation> index) {}

  @override
  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    for (final process in _activeProcesses.toList()) {
      process();
    }
    _activeProcesses.clear();
    if (_ownsWorkDir) {
      final directory = Directory(_workDir);
      if (directory.existsSync()) {
        try {
          directory.deleteSync(recursive: true);
        } on FileSystemException {
          // Best-effort cleanup of the session's own temporary directory.
        }
      }
    }
  }
}

Map<String, Object?> _requireObject(Object? value, String what) {
  if (value is Map<String, Object?>) {
    return value;
  }
  if (value is Map) {
    return <String, Object?>{
      for (final entry in value.entries)
        if (entry.key is String) entry.key as String: entry.value,
    };
  }
  throw ExternalAdapterException('invalid $what: expected a JSON object');
}

bool _optionalBool(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value == null) {
    return false;
  }
  if (value is! bool) {
    throw ExternalAdapterException('invalid adapter flag: $key');
  }
  return value;
}

int _requirePositiveInt(Object? value, String field, String id) {
  if (value is! int || value < 1) {
    throw ExternalAdapterException('invalid $field for $id');
  }
  return value;
}

/// Normalizes a relative or absolute test file path for [Session].
String normalizeSessionPath(String root, String path) =>
    normalizeRelativePath(p.isAbsolute(path) ? relativePath(root, path) : path);

final class _AdapterTimeoutException implements Exception {
  const _AdapterTimeoutException();
}
