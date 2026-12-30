"""Pruebas que demuestran hallazgos de la revision del 2026-10-04.

Cada prueba expresa el comportamiento correcto y esta marcada expectedFailure:
la suite sigue en verde mientras el defecto exista y la prueba aparecera como
"unexpected success" cuando se corrija; entonces hay que retirar el decorador.
Las pruebas del ejecutable se omiten sin EXTRACTOR_EXE.
"""
import copy
import csv
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
from test_extractor import entity, guid, project_parts, st, variables
from test_xml import sample
import sysmac_workflow
import sysmac_xml as exporter


@unittest.skipUnless(os.environ.get("EXTRACTOR_EXE"), "Requiere EXTRACTOR_EXE")
class ExtractorFindings(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="hallazgos-")
        self.addCleanup(self.temp.cleanup)
        self.folder = Path(self.temp.name)

    def extract(self, parts):
        source = self.folder / "p.smc2"
        with zipfile.ZipFile(source, "w") as archive:
            for key, value in parts.items():
                archive.writestr(key, value)
        dest = self.folder / "out"
        result = subprocess.run([os.environ["EXTRACTOR_EXE"], str(source), "-o", str(dest), "-q"],
                                capture_output=True, timeout=60)
        self.assertIn(result.returncode, (0, 2), result.stdout)
        return dest

    def analysis(self, dest):
        return json.loads((dest / "Analisis/Proyecto.json").read_text(encoding="utf-8-sig"))

    def hardware(self, dest):
        with (dest / "Mapa_IO_Hardware.csv").open(encoding="utf-8-sig", newline="") as handle:
            return {row["Variable"]: row for row in csv.DictReader(handle, delimiter=";")}

    def with_globals(self, *rows):
        parts = project_parts()
        parts[guid("globals") + ".xml"] = variables("++D=BOOL\tN=GlobalFlag\tG=VAR_GLOBAL", *rows)
        return parts

    @unittest.expectedFailure
    def test_constant_attribute_is_preserved(self):
        # uSysmacExtractor.pas ParsearLineaDatos no lee Const=1 (125 apariciones en el corpus).
        parts = project_parts()
        parts[guid("a-vars") + ".xml"] += "\n++D=INT\tN=ESTADO_ESPERA\tIV=0\tConst=1\tG=VAR"
        data = self.analysis(self.extract(parts))
        decl = next(v for v in data["variables"] if v["name"] == "ESTADO_ESPERA")
        self.assertIs(decl.get("constant"), True)

    @unittest.expectedFailure
    def test_network_publish_and_edge_attributes_are_preserved(self):
        # NTP (13003 apariciones) y E=UpDirection se descartan sin aviso.
        parts = self.with_globals("++D=BOOL\tN=Pub\tNTP=PublicationOnly\tG=VAR_GLOBAL")
        parts[guid("b-vars") + ".xml"] += "\n++D=BOOL\tN=Activo\tE=UpDirection\tOrd=0\tG=VAR_INPUT"
        text = json.dumps(self.analysis(self.extract(parts)))
        self.assertIn("PublicationOnly", text)
        self.assertIn("UpDirection", text)

    @unittest.expectedFailure
    def test_each_task_keeps_its_own_period_and_programs(self):
        # ExtraerConfig acumula todas las tareas en un unico TPLCConfig: gana la ultima.
        parts = project_parts()
        parts["task-primary.xml"] = ('<Task TaskExecutionCondition="4000" ExecutionPriority="4" TimeOutValue="20000">'
                                     '<AssociatedProgramData ProgramName="A" SequenceNumber="0"/>'
                                     '<AssociatedProgramData ProgramName="L" SequenceNumber="1"/></Task>')
        parts["task-periodic.xml"] = '<Task TaskExecutionCondition="100000" ExecutionPriority="18" TimeOutValue="500000"/>'
        config = (self.extract(parts) / "Configuracion_PLC.txt").read_text(encoding="utf-8-sig")
        self.assertIn("4000 us", config)
        self.assertIn("L", config.split("4000 us", 1)[1].split("100000 us")[0])

    @unittest.expectedFailure
    def test_iobus_output_channel_and_slot(self):
        # Ch1_Out no contiene "Output": se clasifica como DI y el slot se toma de rack#.
        parts = self.with_globals("++D=BOOL\tN=Sirena\tAT=IOBus://rack#0/slot#3/Ch1_Out/Ch1_Out03\tG=VAR_GLOBAL")
        row = self.hardware(self.extract(parts))["Sirena"]
        self.assertEqual(row["Categoria"], "DO")
        self.assertIn("3", row["Slot"])

    @unittest.expectedFailure
    def test_ethercat_variables_reach_hardware_map(self):
        # ClasificarIO descarta ECAT:// (4377 variables en REFINERIA, 0 en el mapa).
        parts = self.with_globals("++D=BOOL\tN=Valvula\tAT=ECAT://node#2/Output Bit 00\tG=VAR_GLOBAL")
        self.assertIn("Valvula", self.hardware(self.extract(parts)))

    @unittest.expectedFailure
    def test_comment_with_closing_delimiter_keeps_declaration_valid(self):
        parts = project_parts()
        parts[guid("a-vars") + ".xml"] += "\n++D=INT\tN=Nivel\tG=VAR\tCom=Rango (0..100) *) peligro"
        code = (self.extract(parts) / "Codigo_Fuente_Completo.txt").read_text(encoding="utf-8-sig")
        line = next(l for l in code.splitlines() if "Nivel" in l and ": INT" in l)
        self.assertEqual(line.count("(*"), line.count("*)"), line)

    @unittest.expectedFailure
    def test_ladder_section_of_mixed_pou_is_visible_in_code(self):
        # GenerarCodigoFuente omite la seccion Ladder si el POU tiene ST.
        root = ET.Element("sysmac")
        sol = entity(root, "Solution", "M", "m-sol")
        pou = entity(sol, "Program", "P", "m-p")
        entity(pou, "Variables", "Vars", "m-vars")
        for key, name in (("m-s1", "S1_ST"), ("m-s2", "S2_Ladder"), ("m-s3", "S3_ST")):
            entity(pou, "PouBody", name, key)
        ladder = json.dumps({"CLs": [{"__type": "F", "Name": "MOVE"}, {"__type": "CMT", "TXT": "Red de consigna"}]})
        parts = {"project.oem": ET.tostring(root, encoding="unicode"),
                 guid("m-vars") + ".xml": variables("++D=INT\tN=x\tG=VAR"),
                 guid("m-s1") + ".xml": st("x := 0;"), guid("m-s2") + ".xml": ladder,
                 guid("m-s3") + ".xml": st("x := 2;")}
        code = (self.extract(parts) / "Codigo_Fuente_Completo.txt").read_text(encoding="utf-8-sig")
        self.assertIn("S2_Ladder", code)

    @unittest.expectedFailure
    def test_numeric_and_time_literals_are_not_variable_references(self):
        # TokenizarST parte T#10ms, 16#FF y 1.0E5 y cuenta ms/FF/E5 como identificadores.
        parts = project_parts()
        parts[guid("a-vars") + ".xml"] += "\n++D=INT\tN=ms\tG=VAR\n++D=INT\tN=FF\tG=VAR"
        parts[guid("a-first") + ".xml"] = st("Shared := 1; Other := 2; Retained := 3; s := '';\nfb(); x := T#10ms; y := 16#FF;")
        data = self.analysis(self.extract(parts))
        refs = {r["variable"] for r in data["variable_references"] if r["pou"] == "A"}
        self.assertFalse({"ms", "FF"} & refs)


class WorkflowFindings(unittest.TestCase):
    def model(self):
        return {"schema_version": 1, "input_sha256": "a", "extraction_warnings": [], "fb_connections": [],
                "data_types": [], "plc": {},
                "pous": [{"name": "F", "kind": "FUNCTION", "return_type": "REAL", "declarations": []}],
                "source_sections": [{"pou": "P", "name": "S1", "language": "ST", "order": 1, "code": "x := 1;"},
                                    {"pou": "P", "name": "S2", "language": "ST", "order": 2, "code": "x := 2;"}],
                "variables": [{"pou": "F", "scope": "VAR_INPUT", "name": "a", "type": "REAL", "order": 1},
                              {"pou": "F", "scope": "VAR_INPUT", "name": "b", "type": "REAL", "order": 2}]}

    def changed(self, mutate):
        before = self.model()
        after = copy.deepcopy(before)
        mutate(after)
        changes = sysmac_workflow.compare(before, after)["changes"]
        return any(v if isinstance(v, bool) else len(v) for v in changes.values())

    @unittest.expectedFailure
    def test_section_execution_order_change_is_reported(self):
        def swap(d):
            d["source_sections"][0]["order"], d["source_sections"][1]["order"] = 2, 1
        self.assertTrue(self.changed(swap))

    @unittest.expectedFailure
    def test_parameter_order_change_is_reported(self):
        def swap(d):
            d["variables"][0]["order"], d["variables"][1]["order"] = 2, 1
        self.assertTrue(self.changed(swap))

    @unittest.expectedFailure
    def test_return_type_change_is_reported(self):
        self.assertTrue(self.changed(lambda d: d["pous"][0].update(return_type="INT")))


class ExporterFindings(unittest.TestCase):
    @unittest.expectedFailure
    def test_missing_warning_fields_are_rejected(self):
        data = sample()
        del data["extraction_warnings"]
        with self.assertRaises(ValueError):
            exporter.build(data)

    @unittest.expectedFailure
    def test_read_only_is_not_exported_as_constant(self):
        # RO en el corpus es EN implicito o _sAXIS_REF; la constante real es Const=1.
        data = sample()
        data["variables"][0]["read_only"] = True
        with self.assertRaises(ValueError):
            exporter.build(data, include_globals=True)

    @unittest.expectedFailure
    def test_scalar_initializer_on_array_is_rejected(self):
        data = sample()
        next(v for v in data["pous"][0]["declarations"] if v["name"] == "Buffer")["initial_value"] = "0"
        with self.assertRaises(ValueError):
            exporter.build(data)

    @unittest.expectedFailure
    def test_retain_parameter_in_function_is_rejected(self):
        data = sample()
        pou = data["pous"][0]
        pou.update(kind="FUNCTION", return_type="REAL")
        pou["declarations"] = [{"name": "a", "type": "REAL", "scope": "VAR_INPUT", "retain": True}]
        with self.assertRaises(ValueError):
            exporter.build(data)

    @unittest.expectedFailure
    def test_manifest_body_hash_matches_parsed_xml(self):
        data = sample()
        data["source_sections"][0]["code"] = "IF Enable THEN\r\n Result := 1.0;\r\nEND_IF;"
        xml, manifest = exporter.build(data)
        text = ET.fromstring(xml).find(".//{%s}ST" % exporter.NS).text
        self.assertEqual(manifest["pous"][0]["body_sha256"], hashlib.sha256(text.encode()).hexdigest())


if __name__ == "__main__":
    unittest.main(verbosity=2)
