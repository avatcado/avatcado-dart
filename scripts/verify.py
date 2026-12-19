"""Build a deterministic pub source archive and install it in a fresh consumer."""

import argparse
import gzip
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import tarfile
import tempfile
from pathlib import Path

from broker import exercise

import api

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "tests/fixtures/contract-v1.json"
RUNNER = ROOT / "scripts/runner"
CI_LOCK = ROOT / "scripts/ci.lock"
VERSION = re.search(
    r"^version: (\d+\.\d+\.\d+)$", (ROOT / "pubspec.yaml").read_text(), re.M
)[1]
NAME = f"avatcado-{VERSION}.tar.gz"
REQUIRED = {
    "registry metadata must describe a possible source",
    "match normalized customer identity without changing submitted values",
    "refuse mixed success envelopes and duplicate JSON values",
    "batch results correspond to every submitted item in order",
    "queued acknowledgements require coherent statuses totals and IDs",
    "rates and webhook receipts cannot contradict the requested action",
    "delivery pages and detail identify an actual attempt",
    "authenticated payloads still require signed IDs and valid evidence",
    "ambiguous errors never authorize another write",
    "an unusable retry header disables automatic retries",
    "preserve terminal statuses when response streams fail or stall",
    "observer failures cannot displace a completed operation",
    "observer codes and service links exclude untrusted values",
    "completed negative retains registry metadata and redacts identifiers",
    "format errors and registry outages stay distinct",
    "complete operation and callback inventory",
    "raw bytes, both header families and inclusive clock limits",
    "duplicate partial stale malformed and mismatched signatures fail closed",
    "authenticated historical and unknown events retain immutable data",
    "completion failure and mixed batch have typed outcomes and signed ids",
    "omitted and explicit flags survive every VAT method",
    "cancel and close stop the active attempt without closing borrowed clients",
    "total budget aborts transport",
    "cancellation interrupts retry delays",
    "eligible retries share a trace and honor retry-after limits",
    "explicit refusal is retryable but uncertain writes are not",
    "malformed success is never a negative check",
    "network errors are redacted and ambiguous writes never repeat",
    "invalid configuration and local inputs stop before dispatch",
    "the app sends only its checkout session to the backend",
    "the backend returns only bounded outcomes after source checks",
    "unsafe app origins and unrecognized replies are rejected",
}


def check_tests(events):
    tests = {}
    passed = set()
    success = False
    for event in events:
        if event["type"] == "testStart":
            case = event["test"]
            tests[case["id"]] = case["name"]
        if event["type"] == "testDone":
            if event["skipped"] or event["result"] != "success" or event.get("retried"):
                raise RuntimeError("Mandatory test skipped, failed or retried")
            if not event.get("hidden"):
                passed.add(tests[event["testID"]])
        if event["type"] == "done":
            success = event["success"]
    ids = {
        "contract " + sample["id"]
        for sample in json.loads(FIXTURE.read_bytes())["cases"]
    }
    missing = REQUIRED.union(ids) - passed
    if not success or len(ids) != 53 or missing:
        raise RuntimeError("Missing or incomplete tests: " + ", ".join(sorted(missing)))
    print(f"{len(passed)} required Dart tests passed")


def hosted_packages(text, consumer=False):
    """Recognize only Pub's locked hosted records and the one local SDK path."""
    items = text.split("packages:\n", 1)[1].split("sdks:\n", 1)[0]
    records = re.findall(r"^  ([a-z0-9_]+):\n((?:    .*\n)+)", items, re.M)
    if (
        not records
        or "".join("  " + name + ":\n" + raw for name, raw in records) != items
    ):
        raise RuntimeError("Unrecognized lockfile structure")
    pins = {}
    local = False
    for name, raw in records:
        if consumer and name == "avatcado" and not local:
            expected = (
                '    dependency: "direct main"\n'
                "    description:\n"
                '      path: "../avatcado"\n'
                "      relative: true\n"
                "    source: path\n"
                f'    version: "{VERSION}"\n'
            )
            if raw != expected:
                raise RuntimeError("Unexpected SDK dependency")
            local = True
            continue
        match = re.fullmatch(
            r'    dependency: (?:transitive|"direct (?:dev|main)")\n'
            r"    description:\n"
            r"      name: ([a-z0-9_]+)\n"
            r'      sha256: "?([a-f0-9]{64})"?\n'
            r'      url: "https://pub.dev"\n'
            r"    source: hosted\n"
            r'    version: "([a-zA-Z0-9.+-]+)"\n',
            raw,
        )
        if not match or name != match[1] or name in pins:
            raise RuntimeError("Unexpected package source or missing checksum")
        pins[name] = (match[3], match[2])
    if local != consumer or not {"crypto", "http"} <= pins.keys():
        raise RuntimeError("Incomplete consumer lockfile")
    return pins


def check_locks(root, consumer):
    shared = hosted_packages(root)
    if not hosted_packages(consumer, True).items() <= shared.items():
        raise RuntimeError("Dependency pins differ between test and consumer")


def members():
    files = {"LICENSE", "CHANGELOG.md", "README.md", "pubspec.yaml"}
    for folder in ["lib", "example"]:
        for item in (ROOT / folder).rglob("*.dart"):
            if (
                item.is_symlink()
                or not item.is_file()
                or any(piece.startswith(".") for piece in item.relative_to(ROOT).parts)
            ):
                raise RuntimeError("Unexpected source file")
            files.add(item.relative_to(ROOT).as_posix())
    return files


def package():
    output = io.BytesIO()
    with gzip.GzipFile(fileobj=output, mode="wb", filename="", mtime=0) as compressed:
        with tarfile.open(
            fileobj=compressed, mode="w", format=tarfile.USTAR_FORMAT
        ) as archive:
            for name in sorted(members()):
                content = (ROOT / name).read_bytes()
                item = tarfile.TarInfo(name)
                item.size = len(content)
                archive.addfile(item, io.BytesIO(content))
    return output.getvalue()


def extract(data, destination):
    required = members()
    destination.mkdir(parents=True)
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
        for item in archive:
            if (
                not item.isfile()
                or item.name not in required
                or item.size > 2 * 1024 * 1024
            ):
                raise RuntimeError("Unexpected package member")
            required.remove(item.name)
            with archive.extractfile(item) as source:
                content = source.read()
            if content != (ROOT / item.name).read_bytes():
                raise RuntimeError("Package content differs from checkout")
            path = destination / item.name
            path.parent.mkdir(parents=True, exist_ok=True)
            with path.open("xb") as file:
                file.write(content)
    if required:
        raise RuntimeError("Incomplete package")


def stage(data, digest, directory):
    if hashlib.sha256(data).hexdigest() != digest:
        raise RuntimeError("Mismatched candidate digest")
    if directory.exists() or directory.is_symlink():
        raise RuntimeError("Provide a fresh directory")
    check_locks(CI_LOCK.read_text(), (RUNNER / "pubspec.lock").read_text())
    sdk, app = directory / "avatcado", directory / "runner"
    extract(data, sdk)
    app.mkdir()
    shutil.copyfile(RUNNER / "pubspec.yaml.txt", app / "pubspec.yaml")
    shutil.copyfile(RUNNER / "pubspec.lock", app / "pubspec.lock")
    for filename in [
        "tool/gateway.dart",
        "tool/transport.dart",
        "test/support/scenarios.dart",
    ]:
        target = app / filename
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ROOT / filename, target)
    shutil.copytree(sdk / "example", app / "example")
    readme = (sdk / "README.md").read_text()
    examples = re.findall(r"```dart\n(.*?)\n```", readme, re.S)
    if len(examples) != 3:
        raise RuntimeError("Missing executable README examples")
    for index, code in enumerate(examples):
        (app / f"example/readme{index}.dart").write_text(code + "\n")
    return sdk, app


def verify(offline, out):
    env = {
        k: v
        for k, v in os.environ.items()
        if not k.startswith(("AVATCADO_", "PUB_TOKEN"))
    }
    env["DART_SUPPRESS_ANALYTICS"] = "true"

    def dart(*argv, cwd=ROOT, capture=False, timeout=180):
        result = subprocess.run(
            ["dart", *argv],
            cwd=cwd,
            check=True,
            env=env,
            text=True,
            stdout=subprocess.PIPE if capture else None,
            timeout=timeout,
        )
        return result.stdout

    local = ROOT / "pubspec.lock"
    if local.exists() and local.read_bytes() != CI_LOCK.read_bytes():
        raise RuntimeError("Review local dependency changes before verification")
    if not local.exists():
        shutil.copyfile(CI_LOCK, local)
    dart(
        "pub",
        "get",
        "--enforce-lockfile",
        "--no-example",
        *(["--offline"] if offline else []),
    )
    dart(
        "format",
        "--output=none",
        "--set-exit-if-changed",
        "lib",
        "example",
        "test",
        "tool",
    )
    dart("analyze", "--fatal-infos")
    results = dart("test", "--reporter", "json", capture=True)
    check_tests(map(json.loads, results.splitlines()))
    api.run()

    data = package()
    digest = hashlib.sha256(data).hexdigest()
    with tempfile.TemporaryDirectory(prefix="dart-consumer-") as directory:
        work = Path(directory)
        sdk, app = stage(data, digest, work / "installed")
        dart("pub", "get", "--offline", "--enforce-lockfile", "--no-example", cwd=app)
        dart("analyze", "--fatal-infos", cwd=app)
        expected = {
            "avatcado_example": "valid",
            "webhook": "test delivery",
            "checkout": "verified\nnegative\neditNumber\ntryLater",
            "readme0": "valid",
            "readme1": "negative\neditNumber\ntryLater",
            "readme2": "test delivery",
        }
        for example, answer in expected.items():
            value = dart(f"example/{example}.dart", cwd=app, capture=True, timeout=30)
            if value.strip() != answer:
                raise RuntimeError("Unexpected example output for " + example)
        for binary in ["gateway", "transport"]:
            dart(
                "compile",
                "exe",
                f"tool/{binary}.dart",
                "-o",
                work / (binary + "-check"),
                cwd=app,
            )
        exercise(work, work, FIXTURE)
        if not offline:
            dart("pub", "publish", "--dry-run", cwd=sdk)

    if data != package():
        raise RuntimeError("Package changed during verification")
    print("Installed checkout, README, callback, gateway and transport checks passed")
    print(NAME, digest)
    if out:
        out.mkdir(parents=True, exist_ok=True)
        with (out / NAME).open("xb") as archive:
            archive.write(data)


if __name__ == "__main__":
    options = argparse.ArgumentParser()
    options.add_argument(
        "--offline",
        action="store_true",
        help="Local cache only, skips the pub.dev publishing dry run",
    )
    options.add_argument("--out", type=Path)
    args = options.parse_args()
    verify(args.offline, args.out)
