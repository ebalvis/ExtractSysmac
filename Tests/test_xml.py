import copy
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
import sysmac_xml as exporter


def sample():
    def v(name, kind, scope, **kw):
        return dict(name=name, type=kind, scope=scope, **kw)
    return {"schema_version": 1, "input_sha256": "fixture", "extraction_warnings": [],
            "pous": [{"name": "FB_Test", "kind": "FUNCTION_BLOCK", "return_type": "",
                      "declarations": [v("Enable", "BOOL", "VAR_INPUT"),
                                       v("Result", "REAL", "VAR_OUTPUT"),
                                       v("State", "INT", "VAR", retain=True, initial_value="0", comment="á & <estado>"),
                                       v("Buffer", "ARRAY[-2..2, 0..1] OF REAL", "VAR"),
                                       v("Counter", "DINT", "VAR_IN_OUT"),
                                       v("Limit", "REAL", "VAR", read_only=True, initial_value="1.0")]}],
            "source_sections": [{"pou": "FB_Test", "name": "Body", "language": "ST", "order": 0,
                                 "guid": "guid-test", "code": "IF Enable THEN\n Result := 1.0;\nEND_IF;"}],
            "variables": [v("GlobalTest", "BOOL", "VAR_GLOBAL", address="%IX0.1")], "data_types": []}


class XMLTests(unittest.TestCase):
    def test_real_iec_namespace_st_attributes_arrays_and_determinism(self):
        xml, manifest = exporter.build(sample(), include_globals=True)
        root = ET.fromstring(xml)
        ns = {"i": exporter.NS}
        self.assertEqual(root.tag, "{" + exporter.NS + "}Project")
        self.assertEqual(root.find(".//i:ST", ns).text, sample()["source_sections"][0]["code"])
        self.assertEqual(len(root.findall(".//i:DimensionSpec", ns)), 2)
        self.assertEqual(root.find(".//i:Vars[@retain='true']/i:Variable", ns).get("name"), "State")
        self.assertEqual(root.find(".//i:Documentation", ns).text, "á & <estado>")
        self.assertEqual(root.find(".//i:Address", ns).get("address"), "0.1")
        self.assertFalse(manifest["sysmac_import_validated"])
        self.assertEqual((xml, manifest), exporter.build(sample(), include_globals=True))

    def test_function_result_local_and_external_dependency(self):
        data = sample()
        p = data["pous"][0]
        p.update(kind="FUNCTION", return_type="REAL")
        p["declarations"] = [{"name": "r", "type": "REAL", "scope": "VAR"},
                             {"name": "ext", "type": "OEM_Type", "scope": "VAR_EXTERNAL"}]
        with self.assertRaisesRegex(ValueError, "dependencia"):
            exporter.build(data)
        xml, manifest = exporter.build(data, external_types=["OEM_Type"])
        self.assertIn(b"ResultType", xml)
        self.assertIn(b"TempVars", xml)
        self.assertEqual(manifest["external_types"], ["OEM_Type"])

    def test_reject_lossy_cases(self):
        for mutate in (
            lambda d: d["extraction_warnings"].append("missing interface"),
            lambda d: d["source_sections"][0].update(language="InlineST"),
            lambda d: d["source_sections"].append(copy.deepcopy(d["source_sections"][0])),
            lambda d: d["pous"][0]["declarations"].append({"name": "state", "type": "INT", "scope": "VAR"}),
            lambda d: d["pous"][0]["declarations"][0].update(scope="UNKNOWN"),
            lambda d: d["pous"][0]["declarations"][0].update(initial_value="[1,2]"),
            lambda d: d["pous"][0]["declarations"][0].update(type="ARRAY[2..0] OF INT"),
            lambda d: d["pous"][0]["declarations"][0].update(name="not.valid"),
            lambda d: d["source_sections"][0].update(code="illegal\x00"),
        ):
            with self.subTest(mutate=mutate):
                data = sample()
                mutate(data)
                with self.assertRaises((ValueError, ET.ParseError)):
                    exporter.build(data)

    def test_selection_does_not_silently_convert_ladder(self):
        data = sample()
        data["pous"].append({"name": "Main", "kind": "PROGRAM", "declarations": []})
        data["source_sections"].append({"pou": "Main", "language": "Ladder/FBD", "order": 0, "code": "{}"})
        with self.assertRaises(ValueError):
            exporter.build(data)
        self.assertEqual(len(exporter.build(data, names=["fb_test"])[1]["pous"]), 1)
        with self.assertRaises(ValueError):
            exporter.build(data, names=["Missing"])

    def test_only_reachable_structs_and_temporary_attributes(self):
        data = sample()
        data["data_types"] = [{"name": "NotUsed", "offset_type": "CJ", "members": []}]
        self.assertEqual(exporter.build(data)[1]["data_types_omitted"], ["NotUsed"])
        data["pous"][0]["declarations"][2]["scope"] = "VAR_TEMP"
        with self.assertRaises(ValueError):
            exporter.build(data)

    def test_local_address_recovered_from_parallel_inventory(self):
        data = sample()
        data["variables"].append({"pou": "FB_Test", "name": "State", "scope": "VAR", "type": "INT", "address": "%MW20"})
        xml, _ = exporter.build(data)
        root = ET.fromstring(xml)
        address = root.find(".//i:Variable[@name='State']/i:Address", {"i": exporter.NS})
        self.assertEqual(address.get("address"), "20")
        data["variables"].append(dict(data["variables"][-1], address="%MW21"))
        with self.assertRaises(ValueError):
            exporter.build(data)
        data = sample()
        data["variables"][0]["retain"] = "false"
        with self.assertRaises(ValueError):
            exporter.build(data)

    def test_cli_refuses_existing_output(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            source = path / "Proyecto.json"
            source.write_text(json.dumps(sample()), encoding="utf-8")
            output = path / "package"
            cmd = [sys.executable, str(Path(exporter.__file__)), str(source), "--output", str(output)]
            self.assertEqual(subprocess.run(cmd, capture_output=True).returncode, 0)
            original = (output / "Proyecto.xml").read_bytes()
            self.assertEqual(subprocess.run(cmd, capture_output=True).returncode, 1)
            self.assertEqual(original, (output / "Proyecto.xml").read_bytes())
            failed = path / "failed"
            cmd = [sys.executable, str(Path(exporter.__file__)), str(source), "--output", str(failed),
                   "--xsd", str(path / "missing.xsd")]
            self.assertEqual(subprocess.run(cmd, capture_output=True).returncode, 1)
            self.assertTrue((failed / "Proyecto.pending.xml").is_file())
            self.assertFalse((failed / "Proyecto.xml").exists())

    @unittest.skipUnless(os.environ.get("IEC_XML_XSD"), "XSD oficial opcional: IEC_XML_XSD")
    def test_official_xsd_and_invalid_document(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "test.xml"
            data = sample()
            data["data_types"] = [{"name": "StateType", "members": [{"name": "Value", "type": "REAL"}]}]
            data["pous"][0]["declarations"].append({"name": "StateData", "type": "StateType", "scope": "VAR"})
            path.write_bytes(exporter.build(data, include_globals=True)[0])
            exporter.validate_xsd(path, Path(os.environ["IEC_XML_XSD"]))
            data["pous"][0].update(kind="FUNCTION", return_type="REAL")
            data["pous"][0]["declarations"][2]["retain"] = False
            path.write_bytes(exporter.build(data)[0])
            exporter.validate_xsd(path, Path(os.environ["IEC_XML_XSD"]))
            fixture = Path(__file__).resolve().parents[1] / "Samples/IEC61131-10/Proyecto.json"
            path.write_bytes(exporter.build(json.loads(fixture.read_text(encoding="utf-8")), include_globals=True)[0])
            exporter.validate_xsd(path, Path(os.environ["IEC_XML_XSD"]))
            path.write_text('<Project xmlns="' + exporter.NS + '"/>')
            with self.assertRaises(ValueError):
                exporter.validate_xsd(path, Path(os.environ["IEC_XML_XSD"]))
            path.write_text('<Unrelated xmlns="urn:wrong"/>')
            with self.assertRaises(ValueError):
                exporter.validate_xsd(path, Path(os.environ["IEC_XML_XSD"]))


if __name__ == "__main__":
    unittest.main()
