# Contributing to mutator_dart

Thanks for taking the time to contribute! This guide covers local setup, pull
requests, verification, and releases. Coding agents should also read
[AGENTS.md](AGENTS.md).

## Setup

The Dart SDK, Node.js, and Java are pinned with [mise](https://mise.jdx.dev/)
(Dart 3.14.5; `pubspec.yaml` requires `>=3.13.0 <4.0.0`; Node 24.16.0 and
Temurin 21.0.13+9 for Quint formal verification). Quint/qntgen are pinned in `package.json` /
`package-lock.json`:

```sh
mise install --locked
dart pub get
npm ci --ignore-scripts
```

Without mise, use a compatible Dart 3.13+ SDK and run `dart pub get`.

## Development Workflow

`main` is protected. Please do not push directly to `main`; every change goes
through a pull request.

1. Create a worktree and topic branch from `origin/main`:

   ```sh
   git fetch origin
   git worktree add ../mutator-dart-<topic> -b <type>/<topic> origin/main
   ```

2. Make your change in the worktree and add or update tests.

3. Run the relevant checks (see below), then commit with a focused message
   (conventional prefixes such as `fix:`, `feat:`, `docs:`, `test:`, `ci:`, or
   `chore:` are appreciated).

4. Push the branch and open a pull request:

   ```sh
   git push -u origin <branch>
   gh pr create --fill
   ```

5. Ensure CI is green, address review comments, and merge the PR through
   GitHub. After merging, return to the original worktree where `main` is
   checked out, then remove the topic worktree/branch and update `main`:

   ```sh
   cd /path/to/original/main-worktree
   git switch main
   git pull --ff-only origin main
   git worktree remove ../mutator-dart-<topic>
   git branch -d <branch>
   ```

## Verification

Run these before opening or updating a PR:

```sh
dart format --output=none --set-exit-if-changed lib bin test tool specs
dart analyze --fatal-infos
dart doc --dry-run
dart run tool/run_tests.dart
```

For targeted iteration, `dart test test/path/to/file_test.dart` works as usual.
`tool/run_tests.dart` is the faster unified runner used in CI: it bundles test
files into one generated entrypoint per worker process (use `--workers N` to
override the CPU-based default).

For broader verification, run:

```sh
dart run tool/verify.dart --stage full
bash tool/run_quint.sh   # Quint simulation, Apalache checks, and generated MBT replay; see specs/quint/README.md
```

Notes for contributors:

- `dart pub publish --dry-run` should report 0 warnings for packaging changes.
- Tests that invoke the CLI or nested `dart test` processes should clean up
  temp directories via `addTearDown` and set explicit timeouts on slow CI.
- Keep `mutatorVersion` in `lib/src/report/mte_report.dart` in sync with
  `pubspec.yaml` (there is a test for this).
- Update `README.md`, `doc/`, and `skills/` for user-visible changes.
- Quint specs live in `specs/quint/`; after editing one, run
  `bash tool/run_quint.sh --update` and commit the regenerated files under
  `specs/quint/generated/` (do not edit generated files by hand).

## Pull Request Expectations

- Keep PRs focused and explain motivation and behavior changes.
- Include tests for new behavior and bug fixes.
- Don't disable or bypass required CI checks; fix the underlying issue.
- Never force-push `main` or published release tags.
- Report security vulnerabilities privately as described in [SECURITY.md](SECURITY.md),
  not in a public issue.

## Releases

Releases are cut with the release script:

```sh
dart run tool/release.dart 0.1.2 --dry-run
dart run tool/release.dart 0.1.2
```

It updates `pubspec.yaml`, `lib/src/report/mte_report.dart`, and prepends a
`CHANGELOG.md` section generated from commits since the last tag (an existing
`## <version>` section is preserved for hand-written notes), runs the checks,
commits and publishes to pub.dev, then creates an annotated `<version>` tag
and pushes it atomically.

Because the script pushes the release commit and tag directly to `main`, on a
protected `main` it requires a maintainer with bypass permission. If direct
pushes are not allowed, use a release branch and PR. The script defaults to
`--branch main` and requires the selected branch to already exist on the remote
at the same commit, so push the new branch before invoking it and pass
`--branch <release-branch>`:

```sh
git fetch origin
git worktree add ../mutator-dart-release-0.1.2 -b release/0.1.2 origin/main
cd ../mutator-dart-release-0.1.2
git push -u origin release/0.1.2
dart run tool/release.dart 0.1.2 --skip-publish --no-push --branch release/0.1.2
git push origin release/0.1.2
gh pr create --base main --head release/0.1.2 --fill
# After merging the PR, return to the original worktree where main is checked
# out. The preparation script created a local tag on the pre-merge commit.
cd /path/to/original/main-worktree
git switch main
git pull --ff-only origin main
git tag -d 0.1.2   # remove the local preparation tag
git tag -a 0.1.2 -m "Release 0.1.2"
git push origin 0.1.2
dart pub publish --force
```

See [AGENTS.md](AGENTS.md) for details.
