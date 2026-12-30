---
name: local-verification
description: Use when preparing a commit, push, PR or merge in mutator_dart. Covers contributor checks and Codex review.
---

1. Follow AGENTS.md. Work on a topic branch. Run `git config core.hooksPath .githooks`, `git fetch origin`, `dart pub get` and `npm ci --ignore-scripts` with the pinned toolchain.
2. Stage focused changes. The commit hook checks staged Dart formatting. Fix failures and stage the corrections.
3. Push from a clean worktree. Let the pre-push hook finish before opening or updating the PR. Run `dart run tool/verify.dart --stage pre-push --since origin/main` explicitly if the hook did not run on behavioral changes. For workflow edits also run `gh actions-lock --verify --fail-on-warning` and `zizmor --persona=pedantic --strict-collection .github`.
4. Check `gh pr checks` and the Codex bot's `codex-review-state:v1` for the latest head. Resolve all findings. Repeat checks after each push. Merge only after green checks and completed review.
