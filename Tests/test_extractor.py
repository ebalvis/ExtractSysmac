"""Pruebas de comportamiento del binario Delphi (Python 3, sin dependencias).

EXTRACTOR_EXE debe apuntar al ejecutable que se quiere verificar.
RUN_LOCAL_FIXTURES=1 habilita tambien los .smc2 disponibles en Tests/.
"""
import hashlib
import csv
import json
import os
import re
from pathlib import Path
import subprocess
import tempfile
import unittest
import uuid
import xml.etree.ElementTree as ET
import zipfile


def guid(name):
    return str(uuid.uuid5(uuid.NAMESPACE_DNS, name))


def st(code):
    root = ET.Element("StructuredTextModel")
    ET.SubElement(root, "Text").text = code
    return ET.tostring(root, encoding="unicode")


def variables(*rows):
    return "[SLWD version=1.0]\n+GN=VAR\n" + "\n".join(rows)


def entity(parent, kind, name, key, **extra):
    return ET.SubElement(parent, "Entity", type=kind, name=name, id=guid(key), **extra)


def project_parts():
    root = ET.Element("sysmac")
    sol = entity(root, "Solution", "Prueba", "solution")
    a = entity(sol, "Program", "A", "a")
    entity(a, "Variables", "Vars", "a-vars")
    entity(a, "PouBody", "Primera", "a-first")
    entity(a, "PouBody", "Segunda", "a-second")
    b = entity(sol, "FunctionBlock", "B", "b")
    entity(b, "Variables", "Vars", "b-vars")
    entity(b, "PouBody", "Cuerpo", "b-code")
    f = entity(sol, "Function", "F", "f")
    entity(f, "Variables", "Vars", "f-vars")
    entity(f, "PouBody", "Cuerpo", "f-code")
    entity(sol, "Variables", "Globals", "globals", subtype="Global")
    ladder = entity(sol, "Program", "L", "l")
    entity(ladder, "Variables", "Vars", "l-vars")
    entity(ladder, "PouBody", "Red", "l-code")
    entity(sol, "FunctionBlock", "Empty", "empty")
    # Orden del ZIP distinto del OEM: el cuerpo completo debe respetar el OEM.
    return {
        "project.oem": ET.tostring(root, encoding="unicode"),
        guid("a-second") + ".xml": st("F();"),
        guid("a-first") + ".xml": st("Shared := 1;\n(* WHILE fake DO (* nested *) END_WHILE; *)\ns := 'REPEAT';\nfb();"),
        guid("a-vars") + ".xml": variables(
            "++D=INT\tN=Shared\tG=VAR\tAT=%D100",
            "++D=INT\tN=Other\tG=VAR",
            "++D=INT\tN=Shared\tG=VAR\tCom=Mejor declaracion",
            "++D=INT\tN=Retained\tG=VAR\tR=1",
            "++D=BOOL\tN=Output\tG=VAR_OUTPUT",
            "++D=INT\tN=IO\tG=VAR_IN_OUT",
            "++D=B\tN=fb\tG=VAR",
            '++D=STRING\tN=s\tG=VAR\tIV=\'"hola"\''),
        guid("b-vars") + ".xml": variables("++D=REAL\tN=Shared\tG=VAR\tAT=%D100"),
        guid("b-code") + ".xml": st("Shared := 2;"),
        guid("f-vars") + ".xml": "[SLWD version=1.0]\n+GN=RETURN\n++D=REAL\tN=F\tG=RETURN",
        guid("f-code") + ".xml": st("F := 3.0;"),
        guid("globals") + ".xml": variables("++D=BOOL\tN=GlobalFlag\tG=VAR_GLOBAL"),
        guid("l-vars") + ".xml": variables("++D=INT\tN=UsedInContact\tG=VAR"),
        guid("l-code") + ".xml": "\ufeff" + json.dumps({
            "metadata": "x" * 150,
            "CLs": [
                {"__type": "IST", "TXT": 's := "comillas";\n(* barra \\ unicode ñ *)'},
                {"nested": {"__type": "FB", "Name": "B", "Var": "fbL",
                            "In": [{"__type": "PRM", "Arg": "i", "Var": "GlobalFlag", "Type": "BOOL"}],
                            "Out": []}},
                {"__type": "IST", "TXT": "F();"},
            ]}, ensure_ascii=False),
    }


class ExtractorTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.exe = Path(os.environ["EXTRACTOR_EXE"]).resolve()
        if not cls.exe.is_file():
            raise RuntimeError(f"No existe el ejecutable: {cls.exe}")

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="extraer-sysmac-")
        self.folder = Path(self.temp.name)
        self.addCleanup(self.temp.cleanup)

    def run_project(self, parts=None, options=(), output=None, name="project.smc2"):
        source = self.folder / name
        with zipfile.ZipFile(source, "w", zipfile.ZIP_DEFLATED) as archive:
            for key, value in (project_parts() if parts is None else parts).items():
                archive.writestr(key, value)
        dest = output or self.folder / "out"
        result = subprocess.run([str(self.exe), str(source), "-o", str(dest), "-q", *options],
                                capture_output=True, timeout=60)
        return result, dest

    def read_analysis(self, dest):
        return json.loads((dest / "Analisis/Proyecto.json").read_text(encoding="utf-8-sig"))

    def test_scopes_duplicates_return_and_retain(self):
        result, dest = self.run_project()
        self.assertEqual(result.returncode, 0, result.stdout)
        data = self.read_analysis(dest)
        shared = [v for v in data["variables"] if v["name"] == "Shared"]
        self.assertEqual({(v["pou"], v["type"]) for v in shared}, {("A", "INT"), ("B", "REAL")})
        self.assertEqual(len(shared), 2)
        self.assertEqual(next(v["comment"] for v in shared if v["pou"] == "A"), "Mejor declaracion")
        self.assertEqual(next(v["address"] for v in shared if v["pou"] == "A"), "%D100")
        a = next(p for p in data["pous"] if p["name"] == "A")
        scopes = {v["name"]: v["scope"] for v in a["declarations"]}
        self.assertEqual(scopes["Output"], "VAR_OUTPUT")
        self.assertEqual(scopes["IO"], "VAR_IN_OUT")
        self.assertEqual(next(p["return_type"] for p in data["pous"] if p["name"] == "F"), "REAL")
        self.assertIn("Empty", {p["name"] for p in data["pous"]})
        self.assertEqual(next(v["pou"] for v in data["variables"] if v["name"] == "GlobalFlag"), "Globals")
        code = (dest / "Codigo_Fuente_Completo.txt").read_text(encoding="utf-8-sig")
        self.assertIn("FUNCTION F : REAL", code)
        self.assertNotIn("\nRETURN\n", code)
        self.assertIn("VAR RETAIN\n", code)
        self.assertIn("VAR_IN_OUT\n", code)
        retained = re.findall(r"VAR RETAIN\n(.*?)END_VAR", code, re.S)
        self.assertTrue(any("Retained" in block for block in retained))
        self.assertFalse(any("Shared" in block or "Other" in block for block in retained))
        self.assertEqual(next(v["initial_value"] for v in data["variables"] if v["name"] == "s"), '\'"hola"\'')
        with (dest / "Mapa_IO_Hardware.csv").open(encoding="utf-8-sig", newline="") as handle:
            hardware = list(csv.DictReader(handle, delimiter=";"))
        self.assertEqual({row["POU"] for row in hardware if row["Variable"] == "Shared"}, {"A", "B"})
        self.assertTrue(all(row["GUIDOrigen"] for row in hardware))

    def test_short_st_order_inline_and_lexical_analysis(self):
        result, dest = self.run_project()
        self.assertEqual(result.returncode, 0, result.stdout)
        data = self.read_analysis(dest)
        sections = data["source_sections"]
        a = [s for s in sections if s["pou"] == "A"]
        self.assertEqual([s["name"] for s in a], ["Primera", "Segunda"])
        self.assertEqual(a[1]["code"].strip(), "F();")
        inline = [s for s in sections if s["language"] == "InlineST"]
        self.assertEqual(len(inline), 2)
        self.assertIn('"comillas"', inline[0]["code"])
        self.assertIn("ñ", inline[0]["code"])
        self.assertEqual(inline[1]["code"], "F();")
        self.assertEqual(len(data["fb_connections"]), 1)
        self.assertFalse(any(d["rule"] == "CYCLE_LOOP" for d in data["diagnostics"]))
        self.assertFalse(any(d["pou"] == "L" and d["rule"] == "LOCAL_WITHOUT_ST_REFERENCE" for d in data["diagnostics"]))
        calls = {(c["caller"], c["callee"]) for c in data["calls"]}
        self.assertTrue({("A", "F"), ("A", "B"), ("L", "F")} <= calls)
        for section in sections:
            if "export_file" in section:
                exported = dest / "Analisis" / section["export_file"]
                self.assertEqual(exported.read_text(encoding="utf-8-sig"), section["code"].replace("\r\n", "\n"))
        full = (dest / "Codigo_Fuente_Completo.txt").read_text(encoding="utf-8-sig")
        self.assertLess(full.index("Seccion: Primera"), full.index("Seccion: Segunda"))

    def test_orphan_st_preserved_and_strict(self):
        parts = {guid("orphan") + ".xml": st("F();")}
        result, dest = self.run_project(parts, options=("-strict",))
        self.assertEqual(result.returncode, 2, result.stdout)
        data = self.read_analysis(dest)
        self.assertTrue(data["extraction_has_warnings"])
        self.assertEqual(data["source_sections"][0]["code"].strip(), "F();")
        self.assertTrue(data["extraction_warnings"])

    def test_xml_entities_cdata_and_short_calls(self):
        parts = project_parts()
        parts[guid("a-first") + ".xml"] = '<StructuredTextModel><Text xml:space="preserve">s := &apos;&amp;quot;&#241;&#x1F642;&apos;;</Text></StructuredTextModel>'
        parts[guid("a-second") + ".xml"] = '<StructuredTextModel><Text><![CDATA[s := \'&quot;\';]]></Text></StructuredTextModel>'
        result, dest = self.run_project(parts)
        self.assertEqual(result.returncode, 0, result.stdout)
        sections = [s for s in self.read_analysis(dest)["source_sections"] if s["pou"] == "A"]
        self.assertEqual(sections[0]["code"].strip(), "s := '&quot;ñ🙂';")
        self.assertEqual(sections[1]["code"].strip(), "s := '&quot;';")

    def test_review_rules_have_source_lines_and_metrics(self):
        parts = project_parts()
        parts[guid("a-first") + ".xml"] = st("// WHILE ignored\n(* REPEAT ignored *)\nWHILE Shared > 0 DO\nShared := Shared - 1;\nEND_WHILE;\n")
        parts[guid("a-second") + ".xml"] = st("\n".join(["IF Shared > 0 THEN Other := 1; END_IF;"] * 301))
        result, dest = self.run_project(parts)
        self.assertEqual(result.returncode, 0, result.stdout)
        data = self.read_analysis(dest)
        loops = [d for d in data["diagnostics"] if d["rule"] == "CYCLE_LOOP"]
        self.assertEqual(len(loops), 1)
        self.assertEqual(loops[0]["line"], 3)
        self.assertTrue((dest / "Analisis" / loops[0]["file"]).is_file())
        rules = {d["rule"] for d in data["diagnostics"]}
        self.assertTrue({"LONG_SECTION", "MANY_DECISIONS"} <= rules)
        metrics = next(s["metrics"] for s in data["source_sections"] if s["name"] == "Segunda")
        self.assertEqual(metrics["control_flow_keywords"], 301)

    def test_malformed_json_and_nested_zip_reported_in_quiet_mode(self):
        parts = project_parts()
        parts[guid("l-code") + ".xml"] = '{"CLs":['
        parts["broken.zip"] = b"not a zip"
        result, dest = self.run_project(parts, options=("-strict",))
        self.assertEqual(result.returncode, 2, result.stdout)
        warnings = self.read_analysis(dest)["extraction_warnings"]
        self.assertEqual(len(warnings), 2)
        self.assertIn(b"AVISO", result.stdout)

    def test_conflicting_duplicate_declarations_are_not_silent(self):
        parts = project_parts()
        parts[guid("a-vars") + ".xml"] += "\n++D=REAL\tN=Shared\tG=VAR\tAT=%D200"
        result, dest = self.run_project(parts, options=("-strict",))
        self.assertEqual(result.returncode, 2, result.stdout)
        data = self.read_analysis(dest)
        self.assertTrue(any("incompatibles" in warning for warning in data["extraction_warnings"]))
        self.assertFalse(any(d["rule"] == "LOCAL_WITHOUT_ST_REFERENCE" for d in data["diagnostics"]))

    def test_empty_unknown_corrupt_and_output_failure(self):
        for parts in ({}, {"random.xml": "<Unrelated/>"}):
            with self.subTest(parts=parts):
                result, _ = self.run_project(parts)
                self.assertEqual(result.returncode, 1, result.stdout)
        blocker = self.folder / "blocker"
        blocker.write_text("file", encoding="utf-8")
        result, _ = self.run_project(output=blocker)
        self.assertEqual(result.returncode, 1, result.stdout)
        bad = self.folder / "bad.smc2"
        bad.write_bytes(b"invalid")
        result = subprocess.run([str(self.exe), str(bad), "-o", str(self.folder / "badout")], capture_output=True)
        self.assertEqual(result.returncode, 1, result.stdout)

    def test_options_and_empty_optional_outputs(self):
        result, dest = self.run_project(options=("-solo-analysis",))
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertTrue((dest / "Analisis/Proyecto.json").is_file())
        self.assertFalse((dest / "Variables_Sysmac.csv").exists())
        result, dest = self.run_project(options=("-solo-csv",), output=self.folder / "csv")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual([p.name for p in dest.iterdir()], ["Variables_Sysmac.csv"])
        result, dest = self.run_project({guid("a-first") + ".xml": st("F();")}, output=self.folder / "empty")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertTrue((dest / "Conexiones_FB.txt").is_file())
        self.assertTrue((dest / "Configuracion_PLC.txt").is_file())

    def test_relative_output_with_forward_slashes(self):
        self.run_project()
        result = subprocess.run([str(self.exe), str(self.folder / "project.smc2"),
                                 "-o", "relative/nested/out", "-solo-analysis"],
                                cwd=self.folder, capture_output=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertTrue((self.folder / "relative/nested/out/Analisis/Proyecto.json").is_file())

    def test_json_is_deterministic_and_input_hash_is_correct(self):
        result, dest = self.run_project()
        self.assertEqual(result.returncode, 0, result.stdout)
        first = (dest / "Analisis/Proyecto.json").read_bytes()
        source = self.folder / "project.smc2"
        expected_hash = hashlib.sha256(source.read_bytes()).hexdigest()
        self.assertEqual(self.read_analysis(dest)["input_sha256"], expected_hash)
        result = subprocess.run([str(self.exe), str(source), "-o", str(dest)], capture_output=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(first, (dest / "Analisis/Proyecto.json").read_bytes())

    @unittest.skipUnless(os.environ.get("RUN_LOCAL_FIXTURES") == "1", "Fixtures locales opcionales")
    def test_local_fixture_corpus(self):
        expected_pins = {
            "AAEmbotellado": 3578, "CraneGuardLMI": 16, "Cucaracha": 3570,
            "embotellado 1": 17, "Embotellado_02_06_26": 3573,
            "Envasado_20_07_2026": 3570, "envasado": 3570,
            "REFINERIA NJ501 V6": 6187, "Seguridad Grua V4": 16,
            "Seguridad Grua_v1": 16, "Seguridad Grua_v2.2": 16,
            "Seguridad Grua_v2": 16, "Seguridad Grua": 16,
            "TRAVEL_2025_V_intalada_ciente": 140, "Versión TFG_Nueva": 3570,
        }
        for source in sorted(Path(__file__).parent.glob("*.smc2")):
            with self.subTest(project=source.name):
                dest = self.folder / source.stem
                result = subprocess.run([str(self.exe), str(source.resolve()), "-o", str(dest), "-strict", "-q"],
                                        capture_output=True, timeout=120)
                self.assertEqual(result.returncode, 0, result.stdout)
                data = self.read_analysis(dest)
                self.assertTrue(data["variables"])
                self.assertTrue(data["pous"])
                self.assertFalse(data["extraction_warnings"])
                if source.stem in expected_pins:
                    self.assertEqual(len(data["fb_connections"]), expected_pins[source.stem])
                self.assertEqual(data["input_sha256"], hashlib.sha256(source.read_bytes()).hexdigest())
                self.assertTrue(all(v["pou"] and v["source_guid"] for v in data["variables"]))


if __name__ == "__main__":
    unittest.main(verbosity=2)
