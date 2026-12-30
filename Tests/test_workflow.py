import copy
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
import sysmac_workflow as workflow
from test_extractor import project_parts


def model():
    return {
        "schema_version": 1, "input_sha256": "before", "extraction_warnings": [],
        "source_sections": [{"pou": "Main", "name": "Body", "language": "ST", "code": "x := 1;"}],
        "variables": [{"pou": "Main", "scope": "VAR", "name": "x", "type": "INT", "retain": False}],
        "fb_connections": [{"section": "Main/Body", "block": "FB", "instance": "fb", "pin": "i", "expression": "x"}],
        "data_types": [{"name": "DUT", "members": [{"name": "x", "type": "INT"}]}],
        "plc": {"model": "NX"},
    }


class CompareTests(unittest.TestCase):
    def test_identical_and_provenance_only_change(self):
        before = model()
        after = copy.deepcopy(before)
        after["input_sha256"] = "after"
        after["source_sections"][0]["guid"] = "new-guid"
        changes = workflow.compare(before, after)["changes"]
        self.assertFalse(any(changes.values()))

    def test_code_declarations_pins_types_and_plc_changes(self):
        before = model()
        after = copy.deepcopy(before)
        after["source_sections"][0]["code"] = "x := 2;"
        after["variables"][0]["type"] = "REAL"
        after["fb_connections"].append(copy.deepcopy(after["fb_connections"][0]))
        after["data_types"][0]["members"][0]["type"] = "REAL"
        after["plc"]["model"] = "NJ"
        data = workflow.compare(before, after)
        changes = data["changes"]
        self.assertEqual(len(changes["sections_changed"]), 1)
        self.assertEqual(changes["variables_changed"][0]["fields"], ["type"])
        self.assertEqual(len(changes["fb_pins_added"]), 1)
        self.assertEqual(len(changes["data_types_changed"]), 1)
        self.assertTrue(changes["plc_changed"])
        self.assertIn("+x := 2;", workflow.markdown_diff(data))

    def test_repeated_items_and_different_scopes_are_preserved(self):
        before = model()
        before["variables"].append({"pou": "Other", "scope": "VAR", "name": "x", "type": "REAL"})
        before["source_sections"].append(copy.deepcopy(before["source_sections"][0]))
        after = copy.deepcopy(before)
        after["variables"][1]["type"] = "LREAL"
        after["source_sections"][1]["code"] = "x := 3;"
        changes = workflow.compare(before, after)["changes"]
        self.assertEqual(changes["variables_changed"][0]["after"]["pou"], "Other")
        self.assertEqual(len(changes["sections_changed"]), 1)


@unittest.skipUnless(os.environ.get("EXTRACTOR_EXE"), "Se necesita EXTRACTOR_EXE")
class WatchTests(unittest.TestCase):
    def test_export_analysis_restart_and_new_snapshot(self):
        with tempfile.TemporaryDirectory(prefix="sysmac-watch-") as temp:
            root = Path(temp)
            folder = root / "exports"
            folder.mkdir()
            source = folder / "project.smc2"
            parts = project_parts()
            def write_export():
                with zipfile.ZipFile(source, "w") as archive:
                    for name, content in parts.items():
                        archive.writestr(name, content)
            write_export()
            command = [sys.executable, str(Path(workflow.__file__)), "watch", str(folder),
                       "--exe", os.environ["EXTRACTOR_EXE"], "--output", str(root / "out"),
                       "--once", "--stable-seconds", "0.01"]
            result = subprocess.run(command, capture_output=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            target = root / "out/project/Analisis/Proyecto.json"
            first = json.loads(target.read_text(encoding="utf-8-sig"))
            result = subprocess.run(command, capture_output=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertNotIn(b"Analizando", result.stdout)
            (target.parent / "Watcher.json").write_text("[]", encoding="utf-8")
            result = subprocess.run(command, capture_output=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn(b"Analizando", result.stdout)
            parts["marker.txt"] = "new snapshot"
            write_export()
            result = subprocess.run(command, capture_output=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            second = json.loads(target.read_text(encoding="utf-8-sig"))
            self.assertNotEqual(first["input_sha256"], second["input_sha256"])
            self.assertTrue((target.parent / first["source_sections"][0]["export_file"]).is_file())
            self.assertTrue((target.parent / second["source_sections"][0]["export_file"]).is_file())

    def test_invalid_export_returns_failure(self):
        with tempfile.TemporaryDirectory(prefix="sysmac-watch-") as temp:
            root = Path(temp)
            (root / "bad.smc2").write_bytes(b"broken")
            result = subprocess.run([sys.executable, str(Path(workflow.__file__)), "watch", str(root),
                                     "--exe", os.environ["EXTRACTOR_EXE"], "--output", str(root / "out"),
                                     "--once", "--stable-seconds", "0.01"], capture_output=True, timeout=30)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
