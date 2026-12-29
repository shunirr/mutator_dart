// Mutation Testing Elements schema v2 JSON and self-contained HTML report.

import 'dart:convert';
import 'dart:io';

import '../core/paths.dart';
import '../core/types.dart';
import '../policy/config.dart';
import '../policy/gate.dart';
import '../policy/status.dart';
import 'text_report.dart';
import 'workflow_findings.dart';

/// mutation-testing-elements release loaded by the HTML report.
const String mteVersion = '3.9.0';

/// Subresource Integrity (SRI) digest for `mutation-testing-elements` [mteVersion].
const String mteIntegrity =
    'sha384-/dXYuoYRvO6rJ0FNtdKR+Hmq5iGrkkSDpc/TGgbSoReog26ZqhLhpSt4l+0Wwew2';

/// Alias matching upstream `MTE_VERSION`.
// ignore: constant_identifier_names
const String MTE_VERSION = mteVersion;

/// Version reported in the MTE `framework` metadata.
const String mutatorVersion = '0.1.0';

const String _criticalReason = 'critical region: must be killed or accepted';

List<String> _killingTests(ReportEntry entry) {
  if (entry.status != MutantStatus.killed) {
    return const <String>[];
  }
  return entry.attribution?.tests ?? entry.killedBy;
}

Object _thresholdNumber(double value) =>
    value == value.truncateToDouble() ? value.toInt() : value;

String? _statusReason(ReportEntry entry, Set<String> childProcess) {
  if (entry.accepted != null) {
    return 'accepted: ${entry.accepted}';
  }
  if (childProcess.contains(entry.mutant.key)) {
    return '$POSSIBLY_IN_CHILD_PROCESS: a test runs the file in a child process, where mutator cannot observe mutants';
  }
  if (entry.reason == 'notInfected') {
    return 'not infected: no covering test reaches it with a value it changes';
  }
  return entry.reason ?? entry.mutant.ignored;
}

/// Builds a `mutation-testing-elements` schema v2 report (with extensions).
Map<String, Object?> formatMutationTestingJson(
  Report report,
  String root, {
  Thresholds thresholds = DEFAULT_THRESHOLDS,
  ReportExtras? extras,
}) {
  final files = <String, Object?>{};
  final tests = <String>{};
  final childProcess = report.childProcessMutants?.toSet() ?? const <String>{};
  final critical = report.criticalMutants?.toSet() ?? const <String>{};
  for (final entry in report.entries) {
    final mutant = entry.mutant;
    final path = relativePath(root, mutant.file);
    final existing = files[path];
    final Map<String, Object?> fileEntry;
    if (existing == null) {
      fileEntry = <String, Object?>{
        'language': 'dart',
        'source': File(mutant.file).readAsStringSync(),
        'mutants': <Map<String, Object?>>[],
      };
      files[path] = fileEntry;
    } else {
      fileEntry = existing as Map<String, Object?>;
    }
    final mutants = fileEntry['mutants']! as List<Map<String, Object?>>;
    final start = mutant.location.start;
    final end = mutant.location.end;
    final scored =
        report.scope == ReportScope.all || entry.focus == ReportFocus.diff;
    final killedBy = scored ? _killingTests(entry) : const <String>[];
    final coveredBy = scored ? entry.coveredBy : const <String>[];
    final record = <String, Object?>{
      'id': mutant.key,
      'mutatorName': mutant.mutator,
      'replacement': mutant.replacement,
      'location': <String, Object?>{
        'start': <String, Object?>{
          'line': start.line,
          'column': start.column + 1,
        },
        'end': <String, Object?>{'line': end.line, 'column': end.column + 1},
      },
      'status': scored ? entry.status.wireName : 'Pending',
      'killedBy': killedBy,
      'coveredBy': coveredBy,
    };
    mutants.add(record);
    if (!scored && entry.focus != ReportFocus.recheck) {
      continue;
    }
    final reason = _statusReason(entry, childProcess);
    final undetectedCritical =
        critical.contains(mutant.key) && isUndetected(entry.status);
    final reasons = <String>[
      if (undetectedCritical) _criticalReason,
      if (!scored) 'Rechecked outside the selection: ${entry.status.wireName}',
      if (reason != null && reason.isNotEmpty) reason,
    ];
    if (reasons.isNotEmpty) {
      record['statusReason'] = reasons.join('; ');
    }
    tests.addAll(coveredBy);
    tests.addAll(killedBy);
  }

  final sortedTests = tests.toList()..sort();
  final testFileTests = <String, List<Map<String, Object?>>>{};
  for (final id in sortedTests) {
    final hashAt = id.indexOf('#');
    final file = id.contains('#') ? id.split('#').first : '';
    final name = hashAt < 0 ? id : id.substring(hashAt + 1);
    testFileTests.putIfAbsent(file, () => <Map<String, Object?>>[]).add(
      <String, Object?>{'id': id, 'name': name},
    );
  }
  final testFiles = <String, Object?>{
    for (final entry in testFileTests.entries)
      entry.key: <String, Object?>{'tests': entry.value},
  };

  final warnings = <Map<String, Object?>>[
    for (final file in extras?.uncollectedTests ?? const <String>[])
      <String, Object?>{
        'kind': 'uncollectedTest',
        'file': file,
        'message': uncollectedMessage(file),
      },
    for (final spawning
        in extras?.childProcessTests ?? const <ChildProcessTest>[])
      <String, Object?>{
        'kind': 'childProcessTest',
        'test': spawning.test,
        'command': spawning.command,
        'message': childProcessMessage(spawning.command),
      },
  ];

  final selectionReasons = extras?.selectionReasons;
  final testChanges = extras?.testChanges;
  return <String, Object?>{
    'schemaVersion': '2',
    'comparison': extras?.comparison ?? 'unavailable',
    'findings': <Map<String, Object?>>[
      for (final finding in workflowFindings(report, extras: extras))
        finding.toJson(),
    ],
    if (selectionReasons != null)
      'selectionReasons': <Map<String, Object?>>[
        for (final reason in selectionReasons) reason.toJson(),
      ],
    if (testChanges != null) 'testChanges': testChanges.toJson(),
    'thresholds': <String, Object?>{
      'high': _thresholdNumber(thresholds.high),
      'low': _thresholdNumber(thresholds.low),
    },
    'projectRoot': root,
    'framework': <String, Object?>{
      'name': 'mutator',
      'version': mutatorVersion,
    },
    'files': files,
    'testFiles': testFiles,
    if (warnings.isNotEmpty) 'warnings': warnings,
    if (report.killMatrix != null)
      'killMatrix': killMatrixToJson(report.killMatrix!),
  };
}

/// Self-contained page: the JSON is inlined and the web component comes from
/// a pinned CDN build.
String formatHtml(Map<String, Object?> json) {
  // `<` keeps `</script>` inside sources from terminating the inline script.
  final data = jsonEncode(json).replaceAll('<', r'\u003c');
  return '''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>mutator report</title>
<script src="https://www.unpkg.com/mutation-testing-elements@$mteVersion/dist/mutation-test-elements.js" integrity="$mteIntegrity" crossorigin="anonymous" referrerpolicy="no-referrer"></script>
</head>
<body>
<mutation-test-report-app title-postfix="mutator">
  Your browser doesn't support custom elements. Please use a modern browser.
</mutation-test-report-app>
<script>
  const app = document.querySelector('mutation-test-report-app');
  app.report = $data;
  function updateTheme() { document.body.style.backgroundColor = app.themeBackgroundColor; }
  app.addEventListener('theme-changed', updateTheme);
  updateTheme();
</script>
</body>
</html>
''';
}
