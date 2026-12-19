"""Stage an extracted SDK and consumer, or list the external dependency pins."""

import argparse
from pathlib import Path

from verify import RUNNER, hosted_packages, stage

parser = argparse.ArgumentParser(description=__doc__)
actions = parser.add_subparsers(dest="command", required=True)
actions.add_parser("pins")
prepare = actions.add_parser("stage")
prepare.add_argument("--archive", required=True, type=Path)
prepare.add_argument("--sha256", required=True)
prepare.add_argument("--out", required=True, type=Path)

if __name__ == "__main__":
    args = parser.parse_args()
    if args.command == "pins":
        for name, (version, digest) in hosted_packages(
            (RUNNER / "pubspec.lock").read_text(), True
        ).items():
            print(digest, f"https://pub.dev/api/archives/{name}-{version}.tar.gz")
    else:
        stage(args.archive.read_bytes(), args.sha256, args.out)
