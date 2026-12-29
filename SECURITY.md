# Security Policy

## Reporting a Vulnerability

If you discover a security vulnerability in `mutator_dart`, please report it privately via GitHub Security Advisories rather than opening a public issue:

- Go to the repository's **Security** tab -> **Advisories** -> **Report a vulnerability**.

Please include steps to reproduce, affected versions, and any relevant configuration or logs. We will acknowledge receipt and work on a fix promptly.

## Supply Chain & Verification

- **GitHub Actions lockfile**: Direct and transitive workflow actions are pinned to immutable commit SHAs and repository IDs in [.github/workflows/actions.lock](.github/workflows/actions.lock), verified in CI by `github/gh-actions-lock` (`--verify --fail-on-warning`).
- **Workflow security audit & runner hardening**: CI runs `zizmor` (`--persona=pedantic --strict-collection`) using a SHA-256-verified release binary and audits outbound runner traffic with `step-security/harden-runner`.
- **Formal-method toolchain**: Quint `0.35.1` and qntgen `0.1.0` are pinned with an npm lockfile (`package-lock.json`) and installed with scripts disabled (`.npmrc` `ignore-scripts=true`). Quint simulation uses its TypeScript backend without fetching an evaluator binary. Apalache `0.62.4` is downloaded from its release URL and checked against a pinned SHA-256 digest before extraction. Regenerated Dart models are verified byte-for-byte against committed artifacts in CI. `zizmor` `v1.33.1` is verified against a pinned SHA-256 digest before execution.
- **HTML report Subresource Integrity**: Self-contained HTML reports (`--reporter html`) load `mutation-testing-elements@3.9.0` with a pinned `sha384` SRI `integrity` hash, `crossorigin="anonymous"`, and `referrerpolicy="no-referrer"`.
- **Toolchain & dependency hygiene**: Dart SDK `3.14.5`, Node.js `24.16.0`, and Temurin Java `21.0.13+9` are pinned in [mise.toml](mise.toml) / [mise.lock](mise.lock); npm dependencies are locked in `package-lock.json` with `ignore-scripts=true`; and [.github/dependabot.yml](.github/dependabot.yml) monitors `github-actions`, `pub`, and `npm` weekly with a 7-day cooldown.
