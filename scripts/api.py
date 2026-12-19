"""Build a reviewable public API snapshot from Dart's compiled documentation."""

import argparse
import html
import json
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DOCS = ROOT / ".build/docs"
SNAPSHOT = ROOT / "api/avatcado.api"


def text(fragment):
    return " ".join(html.unescape(re.sub(r"<[^>]*>", "", fragment)).split())


def declarations(docs):
    seen = set()
    for item in json.loads((docs / "index.json").read_text()):
        name = item["qualifiedName"]
        if item["kind"] == 9:
            signature = "library"
        else:
            body = (docs / item["href"]).read_text()
            if item["kind"] in (3, 5):
                signature = text(re.search(r"<h1>(.*?)</h1>", body, re.S)[1])
                for relation, content in re.findall(
                    r"<dt>(Inheritance|Implemented types)</dt>\s*<dd>(.*?)</dd>",
                    body,
                    re.S,
                ):
                    signature += " | " + relation + " " + text(content)
                if item["kind"] == 5:
                    section = re.search(
                        r'<section class="summary offset-anchor" id="values">(.*?)</section>',
                        body,
                        re.S,
                    )
                    values = re.findall(r'<dt id="(\w+)" class="constant">', section[1])
                    if not values:
                        raise RuntimeError("Missing enum values")
                    signature += " | " + ", ".join(values)
            else:
                section = re.search(
                    r'<section class="multi-line-signature">(.*?)</section>', body, re.S
                )
                if not section:
                    raise RuntimeError("Missing public declaration for " + name)
                signature = text(section[1])
        seen.add(name + " | " + signature)
    if len(seen) < 200:
        raise RuntimeError("Incomplete public documentation")
    return "\n".join(sorted(seen)) + "\n"


def check_api(reviewed, compiled):
    if reviewed != compiled:
        raise RuntimeError("The reviewed and compiled public APIs differ")


def run(update=False):
    subprocess.run(
        ["dart", "doc", "--validate-links", "-o", DOCS], check=True, cwd=ROOT
    )
    current = declarations(DOCS)
    if update:
        SNAPSHOT.parent.mkdir(exist_ok=True)
        SNAPSHOT.write_text(current)
    else:
        check_api(SNAPSHOT.read_text(), current)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--update", action="store_true")
    run(parser.parse_args().update)
