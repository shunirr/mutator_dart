## 0.1.1

- feat: auto-generate CHANGELOG entries in release script
- feat: add release automation script
- docs: reflect pub.dev release in install instructions

## 0.1.0

- Initial Dart and Flutter port of [mizchi/mutator](https://github.com/mizchi/mutator) (`v0.5.15`).
- Diff-driven incremental mutation testing (`--since`, `--scope`, `--watch`, `--shared-cache`) with position-independent AST scope hashing (`cyrb53`).
- Runners: `dart-test`, `flutter-test`, `dart-kernel` (single `.dill` + warm isolate workers), and `external` (protocol v1).
- 22 built-in mutators (20 default, 2 opt-in) plus `nullishMutations`, `numericMutations`, and custom `MutatorPlugin` / `MutatorDefinition` / `MutantIgnorer` APIs.
- Static type checking (`package:analyzer`), sound nullability equivalence proving, weak mutation, arid suppression, `--skip-hangs`, `--skip-subsumed`, and `--minimal-relational`.
- SQLite resume checkpoints, CI sharding (`--shard`), kill-matrix analysis, acceptance workflow (`mutator accept`), test impact selection (`mutator select-tests`), skipped inspection (`mutator skipped`), and shipped AI agent skills (`mutator init-skill`).
- Reporters (`text`, `json`, `html`, `agent`, `simplify`) and GitHub Actions annotations.
