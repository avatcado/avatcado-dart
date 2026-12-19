# Offline package verification

The public library, consumer and native test executables work without an Avatcado account. Use Dart 3.14.4 and Python 3.11 or newer. An isolated build needs a Dart SDK for the target operating system and a cache prepared with the lockfiles from the same source revision.

## Prepare a cache

On a connected machine use a dedicated `PUB_CACHE`. From the reviewed checkout, fetch only public pub.dev dependencies and check their content hashes.

```sh
export PUB_CACHE="$PWD/.build/pub-cache"
cp scripts/ci.lock pubspec.lock
dart pub get --enforce-lockfile --no-example
python3 -B scripts/offline.py pins
```

The last command lists the smaller runtime dependency set with URLs and expected SHA-256 digests from `scripts/runner/pubspec.lock`. Verification checks this set against `scripts/ci.lock`. Transfer `hosted/pub.dev` and `hosted-hashes/pub.dev` to a fresh writable cache on the isolated machine. Keep credentials, global configuration and unrelated packages out of the copy.

## Exercise a source checkout

```sh
python3 -B scripts/test_gates.py
python3 -B scripts/verify.py --offline --out .build/dist
```

Only local sockets are required with a populated cache. The consumer installs the archived SDK through a Dart path dependency. The script runs the examples, compiles the consumer into native executables and checks 53 concurrent requests and five signed callbacks with a loopback service. It also checks connection cancellation, redirect refusal, duplicate retry headers and interrupted 401, 429 and 202 responses. The full workflow adds a connected pub.dev publication dry run.

## Compile the gateway runner separately

Supply an independently verified archive, expected SHA-256 and matching source checkout. Keep builds and test executables in disposable processes without secrets. Set `PUB_CACHE` to the prepared cache. The staging helper validates the digest, extracts an allowlist of regular files and copies the runner sources into a fresh application.

```sh
work=$(mktemp -d)
python3 -B scripts/offline.py stage --archive "$ARCHIVE" --sha256 "$DIGEST" --out "$work/installed"
cd "$work/installed/runner"
dart pub get --offline --enforce-lockfile --no-example
dart compile exe tool/gateway.dart -o "$work/gateway-check"
```

The executable reads `contract.json` from its current directory and requires `AVATCADO_BASE_URL=http://127.0.0.1:PORT`. It uses a fixed synthetic test key. A missing setting, invalid port, other origin or redirect fails the check. The runner requests signed callbacks from `/__sdk/callbacks` only after processing all responses. It prints `Dart gateway checks passed` on success.

The local HTTP test in `scripts/verify.py` is sufficient for ordinary development. A separate trusted controller must authenticate any remote service and verify the complete set of observed calls. Only the local broker address and synthetic data belong in the candidate process.
