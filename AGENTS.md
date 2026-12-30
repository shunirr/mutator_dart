# AGENTS.md

Guidance for AI coding agents working on `mutator_dart`.

## Project Overview

`mutator_dart` is a diff-driven incremental mutation testing engine for Dart and
Flutter, ported from `mizchi/mutator`. The package exposes the `mutator` CLI
(`bin/mutator.dart`) and the Dart library (`lib/mutator_dart.dart`).

Key directories:

- `lib/src/` — engine and CLI implementation: AST/scope analysis, mutators,
  instrumentation, type checking, runners (`dart-test`, `flutter-test`,
  `dart-kernel`, `external`), incremental caches, impact analysis, policy gates,
  reporters, and CLI orchestration.
- `bin/mutator.dart` — CLI entrypoint.
- `test/` — unit, property-based (`kiri_check`), and subprocess/E2E tests;
  hermetic fixture packages live under `test/fixtures/dart_projects/`.
- `test/support/` — shared test helpers (not test suites themselves).
- `tool/` — maintenance scripts:
  - `tool/run_tests.dart` — unified per-worker test runner.
  - `tool/verify.dart` — staged verification runner.
  - `tool/release.dart` — release automation.
  - `tool/run_quint.sh` — Quint + qntgen formal verification and regeneration
    (`--update`).
  - `tool/bootstrap_mutate.dart` — bootstrap mutation gate.
- `specs/quint/` — executable Quint specifications plus qntgen-generated Dart
  models and MBT harnesses (`specs/quint/generated/`).
- `doc/` — user documentation; `skills/` — shipped agent skills.
- `mutator.yaml` / `mutator.accepted.json` — self-hosting mutation gate config.

## Toolchain and Setup

The Dart SDK, Node.js, and Java are pinned with mise (`mise.toml` /
`mise.lock`, currently Dart 3.14.5, Node 24.16.0, and Temurin 21.0.13+9;
`pubspec.yaml` requires `>=3.13.0 <4.0.0`). Quint `0.35.1` and qntgen `0.1.0`
are pinned in `package.json` / `package-lock.json`.

```sh
mise install --locked
mise exec -- dart pub get
npm ci --ignore-scripts
git config core.hooksPath .githooks
```

If `dart` is already on `PATH` (e.g. via a matching SDK), the same commands work
without `mise exec --`.

## Branch and Pull Request Workflow (Required)

`main` is protected. **Do not commit or push directly to `main`.** Every change
must go through a worktree/branch, a pull request, and a merge on GitHub.

1. Sync and create a worktree + topic branch from `origin/main`:

   ```sh
   git fetch origin
   git worktree add ../mutator-dart-<topic> -b <type>/<topic> origin/main
   ```

   Use a conventional prefix such as `feat/`, `fix/`, `docs/`, `ci/`, `test/`,
   or `chore/`.

2. Work in the worktree (`../mutator-dart-<topic>`), keeping changes focused and
   avoiding unrelated edits. Do not modify `pubspec.lock` by hand; it is
   gitignored.

3. Run the verification commands below, then commit with a concise
   conventional-style subject (for example `fix: ...`, `feat: ...`,
   `docs: ...`). Explain the reason for the change in the body when useful.

4. Push the topic branch and open a PR:

   ```sh
   git push -u origin <branch>
   gh pr create --fill
   ```

5. Wait for minimal PR CI and Codex review on the latest head. Resolve all
   findings before merging.

6. Merge on GitHub (`gh pr merge` is fine; respect the repository's allowed
   merge method). Never disable branch protection to bypass checks or reviews.

7. Return to the original worktree where `main` is checked out, then clean up
   the topic worktree and refresh `main`:

   ```sh
   cd /path/to/original/main-worktree
   git switch main
   git pull --ff-only origin main
   git worktree remove ../mutator-dart-<topic>
   git branch -d <branch>
   ```

Force-pushing `main` or published release tags is prohibited.

## Verification

Developers and coding agents **must** enable the tracked hooks in every clone
with `git config core.hooksPath .githooks`. This command is safe to repeat.
Fetch `origin/main` before starting. Local verification must pass **before**
pushing and opening or updating a PR. Push from a clean worktree on the branch
being verified. The hook runs the checks during `git push`, before transfer.

- **Commit** checks only staged Dart blobs. Reproduce with
  `dart run tool/verify.dart --stage pre-commit`.
- **Push** compares the outgoing tip to the remote tip (merge base with
  `origin/main` for new branches). Deletions and documentation-only updates
  skip Dart startup. Shipped skills, hooks, workflows and Dart files count as
  behavioral. Run `dart run tool/verify.dart --stage pre-push --since origin/main`
  to reproduce formatting, strict analysis, docs and package dry runs, the
  bundled suite including E2E, Quint/Apalache and MBT when installed, and
  scoped self-mutation when library or mutation policy files changed.
  Install pinned Node and Java and run `npm ci --ignore-scripts` for formal checks.
  `SKIP_LOCAL_HOOKS=1` bypasses hooks for one command in emergencies. Run the
  equivalent checks manually first.
- **PR** always classifies changes and reports a required checks gate.
  Changes under `.github/` trigger Actions lockfile verification and zizmor.
  Behavioral changes run `dart run tool/verify.dart --stage ci-minimal`
  (format, strict analysis, golden fixtures, core and hook tests).
  Wait for green CI and completed Codex review on the latest head with no
  outstanding findings before merging. There is no duplicate main push run.
- **Daily** at 03:00 JST, main runs the full suite, package checks, Quint,
  Apalache, official MBT replay and unscoped self-mutation if behavior changed
  since the last successful scheduled run. Missing history and manual dispatch
  on main force a run. Locally, `dart run tool/verify.dart --stage full`
  requires formal tools, uses plain `dart test` and scopes mutation with
  `--since` (default `origin/main`). To reproduce daily mutation use
  `dart run bin/mutator.dart --fail-on-survived --max-workers 4`.

Formal-model notes:

- Quint specs live in `specs/quint/*.qnt`; generated Dart models and MBT
  harnesses live in `specs/quint/generated/` and must not be edited by hand.
- Use `bash tool/run_quint.sh --update` after changing a spec, and commit the
  regenerated files with the spec.
- qntgen supports a subset of Quint; verify new constructs with `qntgen check`
  (run inside `tool/run_quint.sh`). Keep models deterministic-exhaustive:
  `init` must assign every state var without reading state, every action must
  assign every state var once, and `step = any { ... }` branches must call
  named actions (bind `nondet ... oneOf(Set(...))` inside each branch).
- Invariants must be plain boolean `val`s so they compile through qntgen and can
  be checked with both `quint run --invariants` and `quint verify --invariants`.
  CI's Apalache checks are bounded to 30 steps for the run clock/cache models
  and 10 for the scheduler; `quint run` is randomized simulation, and
  `--observation` searches for a witness rather than proving liveness.
- Production MBT adapters live in `test/formal/production_mbt_test.dart` and
  are invoked by `tool/run_quint.sh` with official ITF traces. Keep scheduler
  adapter trace concurrency aligned with the Quint model; broader worker
  behavior belongs in `test/exec/shard_scheduler_test.dart`.

Test-writing notes:

- Tests that spawn the CLI or nested `dart test` processes should use temp
  directories and `addTearDown` for cleanup.
- Preserve the `MUTATOR_ACTIVE` / mutation-switching guards that skip heavy
  subprocess tests during self-hosted mutation runs.
- Subprocess tests are slow on CI; give them explicit generous `Timeout`s.
- Keep tests hermetic: fixtures must not depend on the developer's machine,
  home directory, or network (prefer `dart pub get --offline` with online
  fallback).
- The unified runner wraps each test file's `main()` in a `group`; use
  `test()`/`group()` inside `main()` so per-file `setUpAll`/`tearDownAll` stay
  scoped. Avoid library-level annotations that rely on file identity.

## Code Conventions

- Follow the existing Dart 3.13+ style; write code comments in English.
- Keep `lib/mutator_dart.dart` exports and internal APIs consistent; avoid
  breaking public API without a clear reason.
- `mutatorVersion` in `lib/src/report/mte_report.dart` must match the
  `version` in `pubspec.yaml` (enforced by a test and updated by the release
  script).
- Cache/snapshot format changes (`SNAPSHOT_VERSION`, hash inputs) need
  corresponding tests and, where relevant, migration/legacy handling.
- Update `README.md`, `doc/`, and `skills/` when CLI flags, configuration,
  report formats, or user-visible behavior change.

## Release Process

`tool/release.dart` automates releases:

```sh
dart run tool/release.dart 0.1.2 --dry-run
dart run tool/release.dart 0.1.2
```

The script:

1. Preflights a clean, synchronized `main`, a new SemVer version greater than
   the current one, an unused local/remote tag, and that the version is not
   already published on pub.dev.
2. Updates `pubspec.yaml` and `lib/src/report/mte_report.dart`.
3. Prepends a `CHANGELOG.md` section generated from non-merge commits since the
   last numeric tag (`chore(release):` commits excluded). If a `## <version>`
   section already exists, it is kept verbatim for hand-written notes.
4. Runs date-independent checks: format, analyze, docs, and the test suite
   (`--skip-tests` to omit tests).
5. Commits `chore(release): <version>`.
6. Runs `dart pub publish --dry-run` (must report 0 warnings), then
   `dart pub publish --force`.
7. Creates an annotated `<version>` tag (no `v` prefix) and pushes the release
   commit and tag atomically to `origin/main`.

Options: `--yes`, `--skip-tests`, `--skip-publish`, `--no-push`, `--remote`,
`--branch`.

**Branch protection caveat:** step 7 pushes the release commit and tag directly
to `main`. On a protected `main`, run the release script only if you have
permission to bypass the protection for release pushes. Otherwise, release
through a pull request:

```sh
git fetch origin
git worktree add ../mutator-dart-release-0.1.2 -b release/0.1.2 origin/main
cd ../mutator-dart-release-0.1.2

# The script requires the current branch to match --branch and to be synced
# with origin/<branch>, so push the empty branch first.
git push -u origin release/0.1.2
dart run tool/release.dart 0.1.2 --skip-publish --no-push --branch release/0.1.2
git push origin release/0.1.2
gh pr create --base main --head release/0.1.2 --fill

# After merging the PR on GitHub, return to the original worktree where main
# is checked out before switching branches. The script created a local tag on
# the preparation commit, so delete it and recreate it on the merged commit.
cd /path/to/original/main-worktree
git switch main
git pull --ff-only origin main
git tag -d 0.1.2   # remove the local preparation tag; it points at the pre-merge commit
git tag -a 0.1.2 -m "Release 0.1.2"
git push origin 0.1.2
dart pub publish --force
```

Never disable branch protection to force a release. Published versions on
pub.dev are immutable: never reuse a version number or move/retag a published
release tag.
