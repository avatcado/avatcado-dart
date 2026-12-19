# Contributing to Avatcado for Dart

Use Dart 3.14.4 and Python 3.11 or newer. CI also checks Dart 3.13.0. Begin behavior changes with a failing test that uses synthetic values. No API credentials are required.

## Verify the installed package

```sh
cp scripts/ci.lock pubspec.lock
dart pub get --enforce-lockfile --no-example
dart format lib example test tool
dart analyze --fatal-infos
dart test --reporter expanded
python3 -B scripts/test_gates.py
python3 -B scripts/verify.py --out .build/dist
```

Use a fresh output directory for each run. Keep an existing local lock if you have intentional dependency changes to review. The verification command checks formatting, analysis, tests and the generated API. It builds a deterministic source archive, extracts it into a temporary directory, installs that copy in a new consumer and runs all documented examples. Two native executables check concurrent calls, callbacks, cancellation and redirects against an isolated loopback service.

Verification also runs `dart pub publish --dry-run` on the extracted package. It blocks publication warnings and never uploads the package. For local work without external networking, prime the cache and add `--offline`. That mode omits the pub.dev dry run. The public workflow requires the full check.

## Review a change

* Preserve named parameters, optional fields, typed Futures, cancellation and ownership of injected clients.
* Keep all contract scenarios and signed callback tests active. Replace fixtures only with a reviewed synthetic export.
* Review `api/avatcado.api` for API compatibility. Run `python3 -B scripts/api.py --update` on Dart 3.14.4 only after reviewing the diff. Compare against the most recent published version before a release.
* Keep identifiers, provider payloads, access keys and signatures out of diagnostics and issues. Use [private reporting](SECURITY.md) for security issues.
* Update the changelog with the exact candidate version. Keep every README example executable.

## Dependencies

The public library omits its application lock. The CI lock and consumer lock pin hosted versions and content hashes independently. Review both when Dependabot updates the package manifest.

```sh
dart pub upgrade --no-example
cp pubspec.lock scripts/ci.lock
work=$(mktemp -d)
mkdir "$work/avatcado" "$work/runner"
cp pubspec.yaml "$work/avatcado/"
cp -R lib "$work/avatcado/"
cp scripts/runner/pubspec.yaml.txt "$work/runner/pubspec.yaml"
cp scripts/ci.lock "$work/runner/pubspec.lock"
dart pub get --offline --no-example --directory "$work/runner"
cp "$work/runner/pubspec.lock" scripts/runner/pubspec.lock
```

Review every changed pin. Ensure the runtime dependency constraints in `scripts/runner/pubspec.yaml.txt` still match the library. Run the full checks before submitting a dependency update.

## Release review

The read-only workflow emits a candidate source archive identified by commit and SHA-256. A trusted release process must check the digest and source revision against protected staging and review the previous public API before publishing to pub.dev. Missing or failed checks block release. After release, install the exact registry version in a fresh consumer and repeat staging verification. Pause further releases on failure. Use a new version for corrections. Never move an existing release tag.
