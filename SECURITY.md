# Security Policy

## Reporting a Vulnerability

If you discover a security vulnerability in `mutator_dart`, please report it privately via GitHub Security Advisories rather than opening a public issue:

- Go to the repository's **Security** tab -> **Advisories** -> **Report a vulnerability**.

Please include steps to reproduce, affected versions, and any relevant configuration or logs. We will acknowledge receipt and work on a fix promptly.

## Supply Chain & Verification

- GitHub Actions workflow dependencies are pinned to immutable commit SHAs and tracked in [.github/workflows/actions.lock](.github/workflows/actions.lock) via `github/gh-actions-lock`.
- CI enforces lockfile integrity (`gh-actions-lock --verify --fail-on-warning`), audits workflows with `zizmor` (`--persona=pedantic --strict-collection`), and verifies SHA-256 digests for downloaded external tools (`tla2tools.jar` and `zizmor`).
- Dependabot monitors `github-actions` and `pub` dependencies weekly with a 7-day release cooldown.
