## Summary

<!-- What changed and why. Link related issues. -->

## Verification

- [ ] `dart format --output=none --set-exit-if-changed lib bin test tool`
- [ ] `dart analyze --fatal-infos`
- [ ] `dart doc --dry-run`
- [ ] `dart run tool/run_tests.dart` (or targeted `dart test ...`)
- [ ] `bash tool/run_quint.sh` (when changing Quint specs or formal generation)
- [ ] Updated docs (`README.md`, `doc/`, `skills/`) and `CHANGELOG.md` if needed
