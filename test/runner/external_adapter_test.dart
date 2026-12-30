import 'dart:convert';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/runner_contract.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/runner/external_adapter.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart' hide TestLocation;

const String _mockAdapter = r'''
import json, sys

mode = sys.argv[1] if len(sys.argv) > 1 else "ok"
log_path = sys.argv[2] if len(sys.argv) > 2 else ""
request = json.load(sys.stdin)
op = request.get("op")
if log_path:
    with open(log_path, "a") as log:
        log.write(op + "\n")
        log.write(json.dumps({
            key: request[key]
            for key in ("protocol", "op", "workDir", "jobs", "discoveryPending", "ids", "inventory")
            if key in request
        }, sort_keys=True) + "\n")
if request.get("protocol") != 1:
    sys.stderr.write("bad request protocol\n")
    sys.exit(3)
if mode == "exit":
    sys.stderr.write("adapter crashed\n")
    sys.exit(3)
if mode == "bad-json":
    sys.stdout.write("not json")
    sys.exit(0)
if mode == "wrong-protocol":
    json.dump({"protocol": 2, "op": op}, sys.stdout)
    sys.exit(0)
if mode == "wrong-op":
    json.dump({"protocol": 1, "op": "other"}, sys.stdout)
    sys.exit(0)
out = {"protocol": 1, "op": op}
if op == "describe":
    out.update(name="toy", extension=".toy", globalPaths=["tests/", "config"])
    if mode == "prefetch":
        out.update(baselineBeforeDiscovery=True, prefetchDiscovery=True)
    if mode == "bad-name":
        out["name"] = "bad name!"
    if mode == "bad-ext":
        out["extension"] = "toy"
elif op == "fingerprint":
    out["stamp"] = "   " if mode == "empty-stamp" else "stamp-v1"
elif op == "baseline":
    out["passed"] = mode != "baseline-fail"
elif op == "discover":
    records = [
        {"id": "m1", "file": "src/add.toy", "line": 2, "end": 2, "scope": [1, 4], "operator": "replace", "coveredBy": ["test_a"]},
        {"id": "m2", "file": "src/add.toy", "line": 3, "end": 3, "scope": [1, 4], "operator": "replace", "coveredBy": ["test_a", "test_b"]},
    ]
    if mode == "duplicate-site":
        records.append(dict(records[0]))
    elif mode == "bad-path":
        records[0]["file"] = "../src/add.toy"
    elif mode == "missing-file":
        records[0]["file"] = "src/missing.toy"
    elif mode == "line-range":
        records[0]["scope"] = [1, 99]
    elif mode == "discovery-outcome":
        records[0]["outcome"] = "CaughtMutant"
    elif mode == "bad-covered":
        records[0]["coveredBy"] = "test_a"
    elif mode == "wrong-ext":
        records[0]["file"] = "src/add.txt"
    elif mode == "symlink":
        records[0]["file"] = "src/link.toy"
    elif mode == "bad-site":
        records[0]["line"] = 0
    elif mode == "bad-operator":
        records[0]["operator"] = ""
    elif mode == "bad-scope-type":
        records[0]["scope"] = [1]
    out["records"] = records
elif op == "execute":
    if mode == "pipe-child":
        import subprocess, time
        subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"])
        time.sleep(30)
    ids = request.get("ids")
    inventory = request.get("inventory")
    if not isinstance(ids, list) or not isinstance(inventory, list):
        sys.stderr.write("missing execute payload\n")
        sys.exit(3)
    by_id = {site["id"]: site for site in inventory}
    outcomes = {"m1": "CaughtMutant", "m2": "MissedMutant"}
    rows = []
    for key in reversed(ids):
        row = dict(by_id[key])
        row["outcome"] = outcomes.get(key, "MissedMutant")
        rows.append(row)
    if mode == "unviable":
        rows[0]["outcome"] = "Unviable"
    elif mode == "timeout":
        rows[0]["outcome"] = "Timeout"
    elif mode == "missing-outcome":
        rows.pop(0)
    elif mode == "extra-unknown":
        extra = dict(rows[0])
        extra["id"] = "other"
        rows.append(extra)
    elif mode == "extra-known":
        other = "m2" if rows[0]["id"] == "m1" else "m1"
        extra = dict(by_id[other])
        extra["outcome"] = "MissedMutant"
        rows.append(extra)
    elif mode == "duplicate-outcome":
        rows.append(dict(rows[0]))
    elif mode == "stale-span":
        rows[0]["line"] += 1
        rows[0]["end"] += 1
    elif mode == "changed-operator":
        rows[0]["operator"] = "swap"
    elif mode == "covered-by":
        rows[0]["coveredBy"] = ["test_a"]
    elif mode == "no-outcome":
        rows[0].pop("outcome", None)
    elif mode == "null-outcome":
        rows[0]["outcome"] = None
    elif mode == "bad-status":
        rows[0]["outcome"] = "Killed"
    elif mode == "numeric-status":
        rows[0]["outcome"] = 1
    if mode == "execute-wrong-protocol":
        out["protocol"] = 2
    elif mode == "execute-wrong-op":
        out["op"] = "discover"
    out["records"] = rows
else:
    sys.stderr.write("unknown op\n")
    sys.exit(3)
json.dump(out, sys.stdout)
''';

final class _AdapterFixture {
  _AdapterFixture({
    required this.root,
    required this.script,
    required this.log,
  });

  final Directory root;
  final String script;
  final File log;

  List<String> command(String mode) => <String>[
    'python3',
    script,
    mode,
    log.path,
  ];

  List<String> operations() {
    if (!log.existsSync()) {
      return const <String>[];
    }
    final lines = log.readAsLinesSync();
    return <String>[for (var i = 0; i < lines.length; i += 2) lines[i]];
  }

  List<Map<String, Object?>> requests() {
    if (!log.existsSync()) {
      return const <Map<String, Object?>>[];
    }
    final lines = log.readAsLinesSync();
    return <Map<String, Object?>>[
      for (var i = 1; i < lines.length; i += 2)
        jsonDecode(lines[i]) as Map<String, Object?>,
    ];
  }
}

Future<_AdapterFixture> _createFixture() async {
  final root = Directory.systemTemp.createTempSync('mutator_adapter_');
  Directory(p.join(root.path, 'src')).createSync(recursive: true);
  Directory(p.join(root.path, 'tests')).createSync(recursive: true);
  File(p.join(root.path, 'src', 'add.toy'))
      .writeAsStringSync('one\ntwo\nthree\nfour\n');
  File(p.join(root.path, 'tests', 'input')).writeAsStringSync('tests');
  File(p.join(root.path, 'config')).writeAsStringSync('config');
  final script = File(p.join(root.path, 'adapter.py'));
  script.writeAsStringSync(_mockAdapter);
  return _AdapterFixture(
    root: root,
    script: script.path,
    log: File(p.join(root.path, 'adapter.log')),
  );
}

Map<String, Object?> _siteJson({
  String id = 'm1',
  String file = 'src/add.toy',
  int line = 2,
  int end = 2,
  Object? scope = const <int>[1, 4],
  String operator = 'replace',
}) => <String, Object?>{
  'id': id,
  'file': file,
  'line': line,
  'end': end,
  'scope': scope,
  'operator': operator,
};

AdapterSite _site({String id = 'm1'}) => AdapterSite(
  id: id,
  file: 'src/add.toy',
  line: 2,
  end: 2,
  scopeStart: 1,
  scopeEnd: 4,
  operator: 'replace',
);

void main() {
  group('protocol frame validation', () {
    test('accepts only protocol 1 with the expected operation', () {
      final frame = parseAdapterResponse(
        '{"protocol":1,"op":"describe","name":"toy"}',
        expectedOp: 'describe',
      );
      expect(frame['name'], 'toy');
      expect(
        validateAdapterFrame(<Object?, Object?>{
          'protocol': 1,
          'op': 'fingerprint',
        }, expectedOp: 'fingerprint'),
        <String, Object?>{'protocol': 1, 'op': 'fingerprint'},
      );
      expect(
        () => parseAdapterResponse('not json', expectedOp: 'describe'),
        throwsA(isA<ExternalAdapterException>()),
      );
      expect(
        () => parseAdapterResponse(
          '{"protocol":2,"op":"describe"}',
          expectedOp: 'describe',
        ),
        throwsA(isA<ExternalAdapterException>()),
      );
      expect(
        () => parseAdapterResponse(
          '{"protocol":"1","op":"describe"}',
          expectedOp: 'describe',
        ),
        throwsA(isA<ExternalAdapterException>()),
      );
      expect(
        () => parseAdapterResponse('{"op":"describe"}', expectedOp: 'describe'),
        throwsA(isA<ExternalAdapterException>()),
      );
      expect(
        () => parseAdapterResponse(
          '{"protocol":1,"op":"discover"}',
          expectedOp: 'describe',
        ),
        throwsA(isA<ExternalAdapterException>()),
      );
      expect(
        () => parseAdapterResponse('[]', expectedOp: 'describe'),
        throwsA(isA<ExternalAdapterException>()),
      );
      expect(
        () => parseAdapterResponse('{}', expectedOp: ''),
        throwsA(isA<ExternalAdapterException>()),
      );
      expect(
        () => validateAdapterFrame(null, expectedOp: 'describe'),
        throwsA(isA<ExternalAdapterException>()),
      );
    });
  });

  group('description, fingerprint, and baseline validation', () {
    test('adapter names and extensions follow the v1 rules', () {
      expect(isValidAdapterName('toy'), isTrue);
      expect(isValidAdapterName('toy_1-A'), isTrue);
      expect(isValidAdapterName('a' * 80), isTrue);
      expect(isValidAdapterName(''), isFalse);
      expect(isValidAdapterName('a' * 81), isFalse);
      expect(isValidAdapterName('bad name'), isFalse);
      expect(isValidAdapterName('bad.name'), isFalse);
      expect(isValidAdapterName('bad/name'), isFalse);
      expect(isValidAdapterName('toy!'), isFalse);

      expect(isValidAdapterExtension('.toy'), isTrue);
      expect(isValidAdapterExtension('.a'), isTrue);
      expect(isValidAdapterExtension('.java'), isTrue);
      expect(isValidAdapterExtension('toy'), isFalse);
      expect(isValidAdapterExtension('.'), isFalse);
      expect(isValidAdapterExtension(''), isFalse);
      expect(isValidAdapterExtension('.a/b'), isFalse);
      expect(isValidAdapterExtension(r'.a\b'), isFalse);
    });

    test(
      'project-relative global paths reject traversal and absolute paths',
      () {
        expect(isValidProjectRelativePath('tests/'), isTrue);
        expect(isValidProjectRelativePath('config'), isTrue);
        expect(isValidProjectRelativePath('a/b/c'), isTrue);
        expect(isValidProjectRelativePath(''), isFalse);
        expect(isValidProjectRelativePath('/abs'), isFalse);
        expect(isValidProjectRelativePath('../x'), isFalse);
        expect(isValidProjectRelativePath('a/../b'), isFalse);
        expect(isValidProjectRelativePath('a/./b'), isFalse);
        expect(isValidProjectRelativePath('a//b'), isFalse);
        expect(isValidProjectRelativePath('a\\b'), isFalse);
        expect(isValidProjectRelativePath('/'), isFalse);
      },
    );

    test('parses descriptions and optional flags', () {
      final description = parseAdapterDescription(<String, Object?>{
        'name': 'toy',
        'extension': '.toy',
        'globalPaths': <String>['tests/', 'config'],
      });
      expect(description.name, 'toy');
      expect(description.extension, '.toy');
      expect(description.globalPaths, <String>['tests/', 'config']);
      expect(description.baselineBeforeDiscovery, isFalse);
      expect(description.prefetchDiscovery, isFalse);
      expect(description.toJson(), <String, Object?>{
        'name': 'toy',
        'extension': '.toy',
        'globalPaths': <String>['tests/', 'config'],
      });

      final flags = parseAdapterDescription(<String, Object?>{
        'name': 'toy',
        'extension': '.toy',
        'globalPaths': <String>[],
        'baselineBeforeDiscovery': true,
        'prefetchDiscovery': true,
      });
      expect(flags.baselineBeforeDiscovery, isTrue);
      expect(flags.prefetchDiscovery, isTrue);
      expect(flags.toJson()['baselineBeforeDiscovery'], isTrue);
      expect(flags.toJson()['prefetchDiscovery'], isTrue);
      expect(flags.toString(), contains('toy'));
      expect(flags.globalPaths, isEmpty);
    });

    test('rejects malformed descriptions', () {
      Object? bad(Map<String, Object?> overrides) => <String, Object?>{
        'name': 'toy',
        'extension': '.toy',
        'globalPaths': <String>['tests/'],
        ...overrides,
      };
      for (final input in <Object?>[
        null,
        <String, Object?>{},
        bad(<String, Object?>{'name': ''}),
        bad(<String, Object?>{'name': 'bad name'}),
        bad(<String, Object?>{'extension': 'toy'}),
        bad(<String, Object?>{'extension': '.a/b'}),
        bad(<String, Object?>{'globalPaths': 'tests/'}),
        bad(<String, Object?>{
          'globalPaths': <Object?>['../bad'],
        }),
        bad(<String, Object?>{
          'globalPaths': <Object?>[3],
        }),
        bad(<String, Object?>{'baselineBeforeDiscovery': 'yes'}),
        bad(<String, Object?>{'prefetchDiscovery': 1}),
      ]) {
        expect(
          () => parseAdapterDescription(input),
          throwsA(isA<ExternalAdapterException>()),
          reason: '$input',
        );
      }
    });

    test('parses non-empty fingerprints and booleans', () {
      expect(
        parseAdapterFingerprint(<String, Object?>{'stamp': 'stamp-v1'}),
        'stamp-v1',
      );
      for (final input in <Object?>[
        null,
        <String, Object?>{},
        <String, Object?>{'stamp': ''},
        <String, Object?>{'stamp': '   '},
        <String, Object?>{'stamp': 3},
      ]) {
        expect(
          () => parseAdapterFingerprint(input),
          throwsA(isA<ExternalAdapterException>()),
        );
      }
      expect(parseAdapterBaseline(<String, Object?>{'passed': true}), isTrue);
      expect(parseAdapterBaseline(<String, Object?>{'passed': false}), isFalse);
      for (final input in <Object?>[
        null,
        <String, Object?>{},
        <String, Object?>{'passed': 'true'},
        <String, Object?>{'passed': 1},
      ]) {
        expect(
          () => parseAdapterBaseline(input),
          throwsA(isA<ExternalAdapterException>()),
        );
      }
    });
  });

  group('site and discovery validation', () {
    test('countSourceLines mirrors logical line counting', () {
      expect(countSourceLines(''), 0);
      expect(countSourceLines('a'), 1);
      expect(countSourceLines('a\n'), 1);
      expect(countSourceLines('a\nb'), 2);
      expect(countSourceLines('a\nb\n'), 2);
      expect(countSourceLines('a\n\nb\n'), 3);
      expect(countSourceLines('\n'), 1);
      expect(countSourceLines('a\r\nb'), 2);
      expect(countSourceLines('a\r\nb\r\n'), 2);
    });

    test('parses valid sites and enforces span bounds', () {
      final site = parseAdapterSite(
        _siteJson(),
        extension: '.toy',
        fileLines: const <String, int>{'src/add.toy': 4},
      );
      expect(site.id, 'm1');
      expect(site.file, 'src/add.toy');
      expect(site.line, 2);
      expect(site.end, 2);
      expect(site.scopeStart, 1);
      expect(site.scopeEnd, 4);
      expect(site.operator, 'replace');
      expect(site.toJson(), _siteJson());
      expect(site.toString(), contains('m1'));

      final same = parseAdapterSite(_siteJson());
      expect(same, site);
      expect(same.hashCode, site.hashCode);
      expect(same == parseAdapterSite(_siteJson(operator: 'swap')), isFalse);

      final exact = parseAdapterSite(
        _siteJson(line: 4, end: 4, scope: const <int>[4, 4]),
        fileLines: const <String, int>{'src/add.toy': 4},
      );
      expect(exact.scopeEnd, 4);
    });

    test('rejects malformed sites and out-of-range spans', () {
      for (final input in <Object?>[
        null,
        <String, Object?>{},
        _siteJson(id: ''),
        <String, Object?>{..._siteJson(), 'id': 1},
        _siteJson(file: ''),
        _siteJson(file: '../add.toy'),
        _siteJson(file: '/abs/add.toy'),
        _siteJson(file: r'src\add.toy'),
        _siteJson(file: 'src/add.txt'),
        _siteJson(operator: ''),
        <String, Object?>{..._siteJson(), 'operator': 3},
        _siteJson(line: 0),
        <String, Object?>{..._siteJson(), 'line': '2'},
        <String, Object?>{..._siteJson(), 'line': 2.0},
        _siteJson(end: 0),
        _siteJson(end: 1, line: 2),
        _siteJson(scope: const <int>[1]),
        _siteJson(scope: '1-4'),
        _siteJson(scope: const <int>[0, 4]),
        _siteJson(scope: const <int>[3, 4]),
        _siteJson(line: 2, end: 2, scope: const <int>[1, 1]),
        _siteJson(scope: const <Object?>[1, '4']),
      ]) {
        expect(
          () => parseAdapterSite(input, extension: '.toy'),
          throwsA(isA<ExternalAdapterException>()),
          reason: '$input',
        );
      }
      expect(
        () => parseAdapterSite(
          _siteJson(scope: const <int>[1, 5]),
          fileLines: const <String, int>{'src/add.toy': 4},
        ),
        throwsA(isA<ExternalAdapterException>()),
      );
      expect(
        () => parseAdapterSite(
          _siteJson(),
          fileLines: const <String, int>{'other.toy': 4},
        ),
        throwsA(isA<ExternalAdapterException>()),
      );
    });

    test('validates discovery records and rejects duplicates', () {
      final description = AdapterDescription(
        name: 'toy',
        extension: '.toy',
        globalPaths: const <String>['tests/'],
      );
      final record = parseDiscoveryRecord(<String, Object?>{
        ..._siteJson(),
        'coveredBy': <String>['test_a'],
      }, description: description);
      expect(record.site.id, 'm1');
      expect(record.coveredBy, <String>['test_a']);
      expect(record.toString(), contains('m1'));

      final noCoverage = parseDiscoveryRecord(
        _siteJson(),
        description: description,
      );
      expect(noCoverage.coveredBy, isNull);

      final records = parseDiscoveryRecords(<Object?>[
        _siteJson(id: 'a'),
        <String, Object?>{..._siteJson(id: 'b'), 'outcome': null},
      ], description: description);
      expect(records.map((entry) => entry.site.id), <String>['a', 'b']);
      expect(
        parseDiscoveryRecords(const <Object?>[], description: description),
        isEmpty,
      );

      for (final input in <Object?>[
        'not a list',
        <Object?>[_siteJson(id: 'a'), _siteJson(id: 'a')],
        <Object?>[
          <String, Object?>{..._siteJson(), 'outcome': 'CaughtMutant'},
        ],
        <Object?>[
          <String, Object?>{..._siteJson(), 'coveredBy': 'test_a'},
        ],
        <Object?>[
          <String, Object?>{
            ..._siteJson(),
            'coveredBy': <Object?>[1],
          },
        ],
        <Object?>[
          <String, Object?>{
            ..._siteJson(),
            'coveredBy': <String>[''],
          },
        ],
        <Object?>[_siteJson(file: 'src/add.txt')],
      ]) {
        expect(
          () => parseDiscoveryRecords(input, description: description),
          throwsA(isA<ExternalAdapterException>()),
          reason: '$input',
        );
      }
    });
  });

  group('execution outcome reconciliation', () {
    List<AdapterSite> inventory() => <AdapterSite>[
      _site(id: 'm1'),
      _site(id: 'm2'),
    ];

    Map<String, Object?> record(
      String id,
      String outcome, {
      String operator = 'replace',
      String file = 'src/add.toy',
      int line = 2,
    }) => <String, Object?>{
      ..._siteJson(
        id: id,
        operator: operator,
        file: file,
        line: line,
        end: line,
      ),
      'outcome': outcome,
    };

    test(
      'accepts reordered complete batches and preserves requested order',
      () {
        final outcomes = verifyExecutionRecords(
          inventory: inventory(),
          requestedIds: const <String>['m1', 'm2'],
          recordsJson: <Object?>[
            record('m2', 'Timeout'),
            record('m1', 'CaughtMutant'),
          ],
          extension: '.toy',
        );
        expect(outcomes.keys.toList(), <String>['m1', 'm2']);
        expect(outcomes['m1'], AdapterOutcome.caughtMutant);
        expect(outcomes['m2'], AdapterOutcome.timeout);
        expect(AdapterOutcome.parse('Unviable'), AdapterOutcome.unviable);
        expect(
          AdapterOutcome.parse('MissedMutant'),
          AdapterOutcome.missedMutant,
        );
        expect(
          () => AdapterOutcome.parse('Killed'),
          throwsA(isA<ExternalAdapterException>()),
        );
      },
    );

    test('rejects missing, extra, duplicate, and changed outcomes', () {
      final cases = <Object?>[
        'not a list',
        <Object?>[],
        <Object?>[record('m1', 'CaughtMutant'), record('m1', 'CaughtMutant')],
        <Object?>[
          record('m1', 'CaughtMutant'),
          record('other', 'MissedMutant'),
        ],
        <Object?>[record('m1', 'CaughtMutant'), record('m2', 'MissedMutant')],
        <Object?>[record('m1', 'Killed')],
        <Object?>[record('m1', 'CaughtMutant', line: 3)],
        <Object?>[record('m1', 'CaughtMutant', operator: 'swap')],
        <Object?>[record('m1', 'CaughtMutant', file: 'src/other.toy')],
        <Object?>[
          <String, Object?>{
            ...record('m1', 'CaughtMutant'),
            'coveredBy': <String>['t'],
          },
        ],
        <Object?>[
          <String, Object?>{..._siteJson(id: 'm1')},
        ],
        <Object?>[
          <String, Object?>{..._siteJson(id: 'm1'), 'outcome': null},
        ],
        <Object?>[
          <String, Object?>{..._siteJson(id: 'm1'), 'outcome': 3},
        ],
        <Object?>[3],
      ];
      for (final records in cases) {
        expect(
          () => verifyExecutionRecords(
            inventory: inventory(),
            requestedIds: const <String>['m1'],
            recordsJson: records,
            extension: '.toy',
          ),
          throwsA(isA<ExternalAdapterException>()),
          reason: '$records',
        );
      }
    });

    test('rejects invalid inventory and requested ID sets', () {
      expect(
        () => verifyExecutionRecords(
          inventory: <AdapterSite>[
            _site(id: 'm1'),
            _site(id: 'm1'),
          ],
          requestedIds: const <String>['m1'],
          recordsJson: const <Object?>[],
          extension: '.toy',
        ),
        throwsA(isA<ExternalAdapterException>()),
      );
      expect(
        () => verifyExecutionRecords(
          inventory: inventory(),
          requestedIds: const <String>[''],
          recordsJson: const <Object?>[],
          extension: '.toy',
        ),
        throwsA(isA<ExternalAdapterException>()),
      );
      expect(
        () => verifyExecutionRecords(
          inventory: inventory(),
          requestedIds: const <String>['m1', 'm1'],
          recordsJson: const <Object?>[],
          extension: '.toy',
        ),
        throwsA(isA<ExternalAdapterException>()),
      );
      expect(
        () => verifyExecutionRecords(
          inventory: inventory(),
          requestedIds: const <String>['missing'],
          recordsJson: const <Object?>[],
          extension: '.toy',
        ),
        throwsA(isA<ExternalAdapterException>()),
      );
      expect(
        () => verifyExecutionRecords(
          inventory: inventory(),
          requestedIds: const <String>['m1'],
          recordsJson: <Object?>[record('m2', 'MissedMutant')],
          extension: '.toy',
        ),
        throwsA(isA<ExternalAdapterException>()),
      );
    });
  });

  group('ExternalAdapterSession conformance', () {
    late _AdapterFixture fixture;

    setUpAll(() async {
      fixture = await _createFixture();
    });

    tearDown(() {
      if (fixture.log.existsSync()) {
        fixture.log.deleteSync();
      }
    });

    tearDownAll(() {
      if (fixture.root.existsSync()) {
        fixture.root.deleteSync(recursive: true);
      }
    });

    test('performs all five protocol v1 operations', () async {
      final session = await ExternalAdapterSession.connect(
        rootDir: fixture.root.path,
        command: fixture.command('ok'),
        jobs: 2,
      );
      expect(session.isInitialized, isTrue);
      expect(session.description!.name, 'toy');
      expect(session.description!.extension, '.toy');
      expect(session.description!.globalPaths, <String>['tests/', 'config']);
      expect(session.fingerprint, 'stamp-v1');
      expect(fixture.operations(), <String>[
        'describe',
        'fingerprint',
        'discover',
      ]);
      final discoverRequest = fixture.requests()[2];
      expect(discoverRequest['protocol'], 1);
      expect(discoverRequest['op'], 'discover');
      expect(discoverRequest['workDir'], session.workDir);
      expect(discoverRequest['jobs'], 2);

      expect(session.mutants(), hasLength(2));
      final m1 = session.mutants().first;
      expect(m1.key, 'm1');
      expect(m1.file, 'src/add.toy');
      expect(m1.mutator, 'replace');
      expect(m1.location.start.line, 2);
      expect(m1.location.end.line, 2);
      expect(m1.scope.id, 'src/add.toy:1-4');
      expect(m1.scope.location.start.line, 1);
      expect(m1.scope.location.end.line, 4);

      expect(await session.testFiles(), isEmpty);
      expect(await session.relatedTestFiles(const <String>[]), isNull);
      expect(session.excludesTestFile('anything'), isFalse);
      expect(session.configFiles(), <String>[
        p.join(fixture.root.path, 'tests'),
        p.join(fixture.root.path, 'config'),
      ]);

      final dry = await session.dryRun();
      expect(dry.failed, isEmpty);
      expect(dry.tests.map((test) => test.id).toList(), <String>[
        'test_a',
        'test_b',
      ]);
      expect(dry.coverage, <String, List<String>>{
        'test_a': <String>['m1', 'm2'],
        'test_b': <String>['m2'],
      });
      expect(dry.index['test_a']!.taskId, 'test_a');
      expect(dry.index['test_a']!.moduleId, fixture.root.path);
      expect(dry.tests.first.fingerprint, isNotEmpty);
      expect(fixture.operations(), contains('baseline'));
      final baselineRequest = fixture.requests().last;
      expect(baselineRequest['op'], 'baseline');
      expect(baselineRequest['workDir'], session.workDir);
      expect(baselineRequest['jobs'], 2);

      final killed = await session.runMutant('m1', const <String>[
        'test_a',
      ], const RunMutantOptions(timeoutMs: 1000));
      expect(killed.status, MutantStatus.killed);
      expect(killed.killedBy, isEmpty);
      final executeRequest = fixture.requests().last;
      expect(executeRequest['op'], 'execute');
      expect(executeRequest['ids'], <String>['m1']);
      expect((executeRequest['inventory']! as List<Object?>), hasLength(2));
      expect(
        (executeRequest['inventory']! as List<Object?>).first,
        isNot(contains('coveredBy')),
      );

      final survived = await session.runMutant('m2', const <String>[
        'test_a',
        'test_b',
      ], const RunMutantOptions(timeoutMs: 1000));
      expect(survived.status, MutantStatus.survived);
      session.useTestIndex(<String, TestLocation>{});
      final workDir = session.workDir;
      expect(Directory(workDir).existsSync(), isTrue);
      await session.close();
      expect(Directory(workDir).existsSync(), isFalse);
      await session.close();
    });

    test('bounds the timeout when a grandchild inherits both pipes', () async {
      final session = await ExternalAdapterSession.connect(
        rootDir: fixture.root.path,
        command: fixture.command('pipe-child'),
      );
      addTearDown(session.close);
      final result = await session
          .runMutant('m1', ['test_a'], const RunMutantOptions(timeoutMs: 400))
          .timeout(const Duration(seconds: 5));
      expect(result.status, MutantStatus.timeout);
    });

    test(
      'failed discovery cleans up only session-owned work directories',
      () async {
        final explicit = Directory.systemTemp.createTempSync(
          'mutator_explicit_',
        );
        addTearDown(() => explicit.deleteSync(recursive: true));
        for (final workDir in [null, explicit.path]) {
          await expectLater(
            ExternalAdapterSession.connect(
              rootDir: fixture.root.path,
              command: fixture.command('duplicate-site'),
              workDir: workDir,
            ),
            throwsA(isA<ExternalAdapterException>()),
          );
          final actual = fixture.requests().last['workDir'] as String;
          expect(Directory(actual).existsSync(), workDir != null);
        }
      },
    );

    test('maps Unviable and Timeout outcomes', () async {
      final unviable = await ExternalAdapterSession.connect(
        rootDir: fixture.root.path,
        command: fixture.command('unviable'),
      );
      final unviableResult = await unviable.runMutant(
        'm1',
        const <String>[],
        const RunMutantOptions(timeoutMs: 1000),
      );
      expect(unviableResult.status, MutantStatus.runtimeError);
      expect(unviableResult.reason, 'unviable');
      await unviable.close();

      final timedOut = await ExternalAdapterSession.connect(
        rootDir: fixture.root.path,
        command: fixture.command('timeout'),
      );
      final timeoutResult = await timedOut.runMutant(
        'm1',
        const <String>[],
        const RunMutantOptions(timeoutMs: 1000),
      );
      expect(timeoutResult.status, MutantStatus.timeout);
      expect(timeoutResult.timeoutCause, TimeoutCause.time);
      await timedOut.close();
    });

    test('baseline failure is reported without running mutants', () async {
      final session = await ExternalAdapterSession.connect(
        rootDir: fixture.root.path,
        command: fixture.command('baseline-fail'),
      );
      final dry = await session.dryRun();
      expect(dry.failed, <String>['baseline']);
      expect(dry.failures, <String, String>{
        'baseline': 'original tests failed',
      });
      expect(dry.tests, isEmpty);
      expect(dry.coverage, isEmpty);
      await session.close();
    });

    test('records prefetch flags and preserves an explicit workDir', () async {
      final workDir = Directory.systemTemp.createTempSync('mutator_work_');
      try {
        final session = await ExternalAdapterSession.connect(
          rootDir: fixture.root.path,
          command: fixture.command('prefetch'),
          workDir: workDir.path,
        );
        expect(session.description!.baselineBeforeDiscovery, isTrue);
        expect(session.description!.prefetchDiscovery, isTrue);
        await session.dryRun();
        await session.close();
        expect(workDir.existsSync(), isTrue);
      } finally {
        workDir.deleteSync(recursive: true);
      }
    });

    test('rejects unknown mutant keys', () async {
      final session = await ExternalAdapterSession.connect(
        rootDir: fixture.root.path,
        command: fixture.command('ok'),
      );
      await expectLater(
        session.runMutant(
          'unknown',
          const <String>[],
          const RunMutantOptions(timeoutMs: 1000),
        ),
        throwsA(isA<ExternalAdapterException>()),
      );
      await session.close();
    });

    test('rejects lifecycle misuse', () async {
      final session = ExternalAdapterSession(
        rootDir: fixture.root.path,
        command: fixture.command('ok'),
      );
      expect(session.isInitialized, isFalse);
      expect(session.mutants, throwsStateError);
      expect(session.dryRun, throwsA(isA<StateError>()));
      await expectLater(session.initialize(), completes);
      await session.initialize();
      await session.close();
      await expectLater(session.initialize(), throwsA(isA<StateError>()));
      expect(
        () => ExternalAdapterSession(
          rootDir: fixture.root.path,
          command: const <String>[],
        ),
        throwsArgumentError,
      );
      expect(
        () => ExternalAdapterSession(
          rootDir: fixture.root.path,
          command: fixture.command('ok'),
          jobs: 0,
        ),
        throwsArgumentError,
      );
    });

    test('process and frame failures surface as adapter errors', () async {
      for (final mode in <String>[
        'exit',
        'bad-json',
        'wrong-protocol',
        'wrong-op',
        'bad-name',
        'bad-ext',
        'empty-stamp',
      ]) {
        await expectLater(
          ExternalAdapterSession.connect(
            rootDir: fixture.root.path,
            command: fixture.command(mode),
          ),
          throwsA(isA<ExternalAdapterException>()),
          reason: mode,
        );
      }
      await expectLater(
        ExternalAdapterSession.connect(
          rootDir: fixture.root.path,
          command: <String>['definitely-not-a-real-command-t18'],
        ),
        throwsA(isA<ExternalAdapterException>()),
      );
    });

    test('rejects invalid discovered sites and sources', () async {
      for (final mode in <String>[
        'duplicate-site',
        'bad-path',
        'missing-file',
        'line-range',
        'discovery-outcome',
        'bad-covered',
        'wrong-ext',
        'bad-site',
        'bad-operator',
        'bad-scope-type',
      ]) {
        await expectLater(
          ExternalAdapterSession.connect(
            rootDir: fixture.root.path,
            command: fixture.command(mode),
          ),
          throwsA(isA<ExternalAdapterException>()),
          reason: mode,
        );
      }
    });

    test('rejects symlinked sources outside the workspace', () async {
      final outside = Directory.systemTemp.createTempSync('mutator_outside_');
      try {
        final target = File(p.join(outside.path, 'target.toy'))
          ..writeAsStringSync('one\ntwo\nthree\nfour\n');
        Link(p.join(fixture.root.path, 'src', 'link.toy'))
            .createSync(target.path);
        await expectLater(
          ExternalAdapterSession.connect(
            rootDir: fixture.root.path,
            command: fixture.command('symlink'),
          ),
          throwsA(isA<ExternalAdapterException>()),
        );
      } finally {
        final link = Link(p.join(fixture.root.path, 'src', 'link.toy'));
        if (link.existsSync()) {
          link.deleteSync();
        }
        outside.deleteSync(recursive: true);
      }
    });

    test('rejects malformed execution responses', () async {
      for (final mode in <String>[
        'missing-outcome',
        'extra-unknown',
        'extra-known',
        'duplicate-outcome',
        'stale-span',
        'changed-operator',
        'covered-by',
        'no-outcome',
        'null-outcome',
        'bad-status',
        'numeric-status',
        'execute-wrong-protocol',
        'execute-wrong-op',
      ]) {
        final session = await ExternalAdapterSession.connect(
          rootDir: fixture.root.path,
          command: fixture.command(mode),
        );
        await expectLater(
          session.runMutant(
            'm1',
            const <String>[],
            const RunMutantOptions(timeoutMs: 1000),
          ),
          throwsA(isA<ExternalAdapterException>()),
          reason: mode,
        );
        await session.close();
      }
    });
  });

  group('protocol v1 validator PBT', () {
    property('out-of-range spans are rejected and valid spans accepted', () {
      forAll(
        combine4(
          integer(min: 1, max: 8),
          integer(min: 1, max: 8),
          integer(min: 1, max: 8),
          integer(min: 1, max: 8),
        ),
        ((int, int, int, int) values) {
          final (line, end, scopeStart, scopeEnd) = values;
          final json = _siteJson(
            line: line,
            end: end,
            scope: <int>[scopeStart, scopeEnd],
          );
          final valid =
              scopeStart <= line &&
              line <= end &&
              end <= scopeEnd &&
              scopeEnd <= 5;
          if (valid) {
            final site = parseAdapterSite(
              json,
              extension: '.toy',
              fileLines: const <String, int>{'src/add.toy': 5},
            );
            expect(site.line, line);
            expect(site.end, end);
            expect(site.scopeStart, scopeStart);
            expect(site.scopeEnd, scopeEnd);
          } else {
            expect(
              () => parseAdapterSite(
                json,
                extension: '.toy',
                fileLines: const <String, int>{'src/add.toy': 5},
              ),
              throwsA(isA<ExternalAdapterException>()),
              reason: '$values',
            );
          }
        },
        maxExamples: 100,
      );
    });

    property('execution batches reconcile exactly or reject mutations', () {
      forAll(combine2(integer(min: 1, max: 6), integer(min: 0, max: 4)), (
        (int, int) values,
      ) {
        final (mask, kind) = values;
        final inventory = <AdapterSite>[
          _site(id: 'm1'),
          _site(id: 'm2'),
          _site(id: 'm3'),
        ];
        final selected = <String>[
          for (var bit = 0; bit < 3; bit++)
            if (((mask >> bit) & 1) == 1) 'm${bit + 1}',
        ];
        const statuses = <String>[
          'CaughtMutant',
          'MissedMutant',
          'Unviable',
          'Timeout',
        ];
        Map<String, Object?> row(String id, String outcome) =>
            <String, Object?>{
              ..._siteJson(id: id, line: 2, end: 2),
              'outcome': outcome,
            };
        final records = <Object?>[
          for (var i = selected.length - 1; i >= 0; i--)
            row(selected[i], statuses[(mask + i) % statuses.length]),
        ];
        if (kind == 1) {
          records.add(records.first);
        } else if (kind == 2) {
          records.removeLast();
        } else if (kind == 3) {
          records.add(row('extra', 'MissedMutant'));
        } else if (kind == 4) {
          records.add(row(selected.first, 'Killed'));
        }
        if (kind == 0) {
          final outcomes = verifyExecutionRecords(
            inventory: inventory,
            requestedIds: selected,
            recordsJson: records,
            extension: '.toy',
          );
          expect(outcomes.keys.toList(), selected);
          for (final id in selected) {
            expect(outcomes[id]!.wireName, isIn(statuses));
          }
        } else if (kind == 4) {
          // Replace the first record's status with an invalid string.
          final first = Map<String, Object?>.from(records.first! as Map)
            ..['outcome'] = 'Killed';
          final invalid = <Object?>[first, ...records.skip(1)];
          expect(
            () => verifyExecutionRecords(
              inventory: inventory,
              requestedIds: selected,
              recordsJson: invalid,
              extension: '.toy',
            ),
            throwsA(isA<ExternalAdapterException>()),
            reason: '$values',
          );
        } else {
          expect(
            () => verifyExecutionRecords(
              inventory: inventory,
              requestedIds: selected,
              recordsJson: records,
              extension: '.toy',
            ),
            throwsA(isA<ExternalAdapterException>()),
            reason: '$values',
          );
        }
      }, maxExamples: 100);
    });

    property('frames accept only protocol 1 and matching operations', () {
      forAll(
        combine2(integer(min: 0, max: 3), string(minLength: 0, maxLength: 12)),
        ((int, String) values) {
          final (protocol, op) = values;
          final frame = <String, Object?>{'protocol': protocol, 'op': op};
          final valid = protocol == 1 && op == 'describe';
          if (valid) {
            expect(
              validateAdapterFrame(frame, expectedOp: 'describe')['op'],
              'describe',
            );
          } else {
            expect(
              () => validateAdapterFrame(frame, expectedOp: 'describe'),
              throwsA(isA<ExternalAdapterException>()),
              reason: '$values',
            );
          }
        },
        maxExamples: 80,
      );
    });
  });
}
