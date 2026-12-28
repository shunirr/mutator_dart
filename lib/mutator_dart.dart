/// Diff-driven incremental mutation testing engine for Dart and Flutter.
///
/// Re-exports the pure core, AST and scope analyzer, built-in mutators and
/// plugin contracts, mutation-switching instrumenter, static type checker,
/// incremental caches, execution scheduler, policy gates, reporters, runners,
/// and CLI orchestration API.
library;

export 'src/ast/callgraph.dart';
export 'src/ast/facts.dart';
export 'src/ast/scope_tracker.dart';
export 'src/ast/walker.dart';
export 'src/cache/consumers.dart';
export 'src/cache/coverage_cache.dart';
export 'src/cache/reuse.dart' hide scopeTable;
export 'src/cache/snapshot_paths.dart';
export 'src/cache/snapshot_store.dart';
export 'src/cache/typecheck_cache.dart';
export 'src/cli/cli_runner.dart';
export 'src/cli/init_skill.dart';
export 'src/cli/progress.dart';
export 'src/cli/run.dart';
export 'src/cli/watch.dart';
export 'src/core/arid.dart';
export 'src/core/ci_shard.dart';
export 'src/core/classify.dart';
export 'src/core/diff.dart';
export 'src/core/disable.dart';
export 'src/core/hash.dart';
export 'src/core/paths.dart';
export 'src/core/plan.dart';
export 'src/core/plugin.dart';
export 'src/core/regex.dart';
export 'src/core/relational.dart';
export 'src/core/runner_contract.dart';
export 'src/core/sample.dart';
export 'src/core/span_editor.dart';
export 'src/core/text.dart';
export 'src/core/types.dart';
export 'src/exec/checkpoint.dart';
export 'src/exec/estimate.dart';
export 'src/exec/run_clock.dart';
export 'src/exec/shard_scheduler.dart' hide killingTests;
export 'src/exec/tally.dart' hide NotRunCounts;
export 'src/exec/timeout_retry.dart' hide RetryCounts;
export 'src/git/git_client.dart';
export 'src/impact/select_tests.dart';
export 'src/impact/since.dart';
export 'src/impact/test_impact.dart';
export 'src/instrument/emit.dart';
export 'src/instrument/instrument.dart';
export 'src/instrument/placement.dart';
export 'src/instrument/runtime_template.dart';
export 'src/mutators/control_mutators.dart';
export 'src/mutators/literal_mutators.dart';
export 'src/mutators/loop_step.dart';
export 'src/mutators/operator_mutators.dart';
export 'src/mutators/opt_in_plugins.dart';
export 'src/mutators/registry.dart';
export 'src/mutators/semantic_mutators.dart';
export 'src/policy/accepted.dart';
export 'src/policy/config.dart'
    hide Shard, parseShard, shardName, validateShard;
export 'src/policy/critical.dart';
export 'src/policy/gate.dart';
export 'src/policy/kill_matrix.dart';
export 'src/policy/options.dart';
export 'src/policy/status.dart';
export 'src/report/agent_report.dart';
export 'src/report/baseline_report.dart';
export 'src/report/mte_report.dart';
export 'src/report/simplify_report.dart';
export 'src/report/text_report.dart';
export 'src/report/workflow_findings.dart';
export 'src/runner/dart_test_session.dart';
export 'src/runner/external_adapter.dart';
export 'src/runner/kernel_session.dart';
export 'src/runner/process_guard.dart';
export 'src/runner/runtime_package.dart';
export 'src/runner/shadow_workspace.dart';
export 'src/typecheck/checker.dart';
export 'src/typecheck/diagnostic_diff.dart';
export 'src/typecheck/equivalence.dart';
