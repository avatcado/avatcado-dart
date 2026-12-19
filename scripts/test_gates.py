import io
import json
import tarfile
import tempfile
import unittest
from pathlib import Path

from verify import REQUIRED, FIXTURE, check_locks, check_tests, extract, stage

from api import check_api


class Gates(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.directory = Path(work.name)

    def test_missing_contract_stops_candidate(self):
        with self.assertRaises(RuntimeError):
            check_tests([{"type": "done", "success": True}])

    def test_ignored_scenario_stops_candidate(self):
        with self.assertRaisesRegex(RuntimeError, "skipped"):
            check_tests(
                [
                    {
                        "type": "testDone",
                        "skipped": True,
                        "testID": 1,
                        "result": "success",
                    }
                ]
            )

    def test_every_reviewed_check_is_required(self):
        names = {
            "contract " + row["id"]
            for row in json.loads(FIXTURE.read_bytes())["cases"]
        } | REQUIRED
        for missing in [
            "preserve terminal statuses when response streams fail or stall",
            "match normalized customer identity without changing submitted values",
            "authenticated payloads still require signed IDs and valid evidence",
        ]:
            events = []
            for index, name in enumerate(sorted(names - {missing})):
                events.append({"type": "testStart", "test": {"id":index, "name":name}})
                events.append({"type":"testDone", "testID":index, "skipped":False, "result":"success"})
            events.append({"type":"done", "success":True})
            with self.assertRaisesRegex(RuntimeError, missing):
                check_tests(events)

    def test_api_change_requires_review(self):
        with self.assertRaises(RuntimeError):
            check_api("String id", "int id")

    def test_unexpected_and_linked_members_are_rejected(self):
        for name, kind in [
            ("README.md", tarfile.SYMTYPE),
            ("private.txt", tarfile.REGTYPE),
        ]:
            data = io.BytesIO()
            with tarfile.open(fileobj=data, mode="w:gz") as archive:
                item = tarfile.TarInfo(name)
                item.type = kind
                archive.addfile(item)
            with self.assertRaises(RuntimeError):
                extract(data.getvalue(), self.directory / name)

    def test_changed_digest_stops_before_extraction(self):
        path = self.directory / "work"
        with self.assertRaisesRegex(RuntimeError, "digest"):
            stage(b"unexpected archive", "b" * 64, path)
        self.assertFalse(path.exists())

    def test_corrupt_package_fails(self):
        with self.assertRaises(tarfile.ReadError):
            extract(b"corrupt", self.directory / "extract")

    def test_missing_and_new_dependency_pins_fail(self):
        source = Path(__file__).parent
        root = (source / "ci.lock").read_text()
        consumer = (source / "runner/pubspec.lock").read_text()
        check_locks(root, consumer)
        for changed in [
            consumer.replace("https://pub.dev", "https://example.test"),
            consumer.replace("name: crypto", "name: alternate"),
            consumer.replace("sha256:", "unhashed:"),
        ]:
            with self.assertRaises(RuntimeError):
                check_locks(root, changed)


if __name__ == "__main__":
    unittest.main()
