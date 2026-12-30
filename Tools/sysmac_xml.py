"""Exportador experimental IEC 61131-10 Ed.1 para POUs ST de Proyecto.json.

No modifica .smc2, no controla Sysmac y no demuestra equivalencia funcional.
Biblioteca estandar; validacion XSD opcional mediante PowerShell/.NET en Windows.
"""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

from sysmac_workflow import analysis_path, read_analysis

NS = "www.iec.ch/public/TC65SC65BWG7TF10"
XSI = "http://www.w3.org/2001/XMLSchema-instance"
ET.register_namespace("", NS)
ET.register_namespace("xsi", XSI)
IDENT = re.compile(r"[A-Za-z_][A-Za-z_0-9]*\Z")
ELEMENTARY = set("BOOL BYTE WORD DWORD LWORD SINT INT DINT LINT USINT UINT UDINT ULINT REAL LREAL TIME LTIME DT LDT TOD LTOD STRING WSTRING CHAR WCHAR".split())
KINDS = {"PROGRAM": "Program", "FUNCTION_BLOCK": "FunctionBlock", "FUNCTION": "Function"}
PARAMS = {"VAR_INPUT": "InputVars", "VAR_OUTPUT": "OutputVars", "VAR_IN_OUT": "InoutVars"}


def element(parent, tag, text=None, **attributes):
    node = ET.SubElement(parent, f"{{{NS}}}{tag}", attributes)
    node.text = text
    return node


def identifier(name):
    if not isinstance(name, str) or not IDENT.fullmatch(name):
        raise ValueError(f"Identificador no soportado (no se renombra): {name!r}")
    return name


def unique(items, context):
    counts = Counter(identifier(i["name"]).casefold() for i in items)
    duplicates = [name for name, count in counts.items() if count > 1]
    if duplicates:
        raise ValueError(f"Nombres ambiguos en {context}: {duplicates}")


def type_ref(parent, tag, value, known, dependencies):
    if not isinstance(value, str) or not value.strip():
        raise ValueError("Tipo ausente")
    value = value.strip()
    node = element(parent, tag)
    array = re.fullmatch(r"ARRAY\s*\[([^]]+)\]\s*OF\s*(.+)", value, re.I)
    if array:
        spec = element(node, "InstantlyDefinedType", **{f"{{{XSI}}}type": "ArrayTypeSpec"})
        type_ref(spec, "BaseType", array[2], known, dependencies)
        for index, bounds in enumerate(array[1].split(","), 1):
            match = re.fullmatch(r"\s*(-?\d+)\s*\.\.\s*(-?\d+)\s*", bounds)
            if not match or int(match[1]) > int(match[2]):
                raise ValueError(f"Limites ARRAY no soportados: {bounds}")
            dimension = element(spec, "DimensionSpec", dimensionNumber=str(index))
            element(dimension, "IndexRange", lower=match[1], upper=match[2])
    else:
        upper = value.upper()
        if upper in ELEMENTARY or re.fullmatch(r"W?STRING\[\d+\]", upper):
            value = upper
        else:
            identifier(value)
            if value.casefold() not in known:
                raise ValueError(f"Tipo sin declaracion o dependencia explicita: {value}")
            if known[value.casefold()] == "external":
                dependencies.add(value)
        element(node, "TypeName", value)
    return node


def variable(parent, tag, item, known, dependencies, **attrs):
    node = element(parent, tag, name=identifier(item["name"]), **attrs)
    if item.get("comment"):
        element(node, "Documentation", item["comment"], **{f"{{{XSI}}}type": "SimpleText"})
    type_ref(node, "Type", item["type"], known, dependencies)
    initial = item.get("initial_value", "")
    if initial:
        # Composite initializers require an IEC parser; never hide them in SimpleValue.
        if re.search(r"[\[\](){}]", initial) and not re.fullmatch(r"(?:WSTRING#|STRING#)?(['\"]).*\1", initial, re.S):
            raise ValueError(f"Inicializador compuesto no soportado: {item['name']}")
        element(element(node, "InitialValue"), "SimpleValue", value=initial)
    address = item.get("address", "")
    if address:
        match = re.fullmatch(r"%([IQM])([XBWDL])(\d+(?:\.\d+)*)", address, re.I)
        if not match:
            raise ValueError(f"Direccion no soportada: {address}")
        element(node, "Address", location=match[1].upper(), size=match[2].upper(), address=match[3])
    return node


def build(data, names=None, external_types=(), include_globals=False):
    if type(data.get("schema_version")) is not int or data["schema_version"] != 1:
        raise ValueError("Esquema de analisis no soportado")
    if data.get("extraction_has_warnings") or data.get("extraction_warnings"):
        raise ValueError("La extraccion tiene avisos; resolverlos antes de exportar")
    for field in ("pous", "source_sections", "variables", "data_types"):
        if not isinstance(data.get(field), list) or any(not isinstance(item, dict) for item in data[field]):
            raise ValueError(f"Coleccion de analisis invalida: {field}")
    for item in data["pous"]:
        if not isinstance(item.get("declarations"), list):
            raise ValueError("Declaraciones POU invalidas")
    for item in data["variables"] + [v for p in data["pous"] for v in p["declarations"]]:
        if not isinstance(item, dict):
            raise ValueError("Declaracion invalida")
        for key in ("retain", "read_only"):
            if key in item and not isinstance(item[key], bool):
                raise ValueError(f"Atributo {key} debe ser booleano")
    if any(not isinstance(s.get("code"), str) for s in data["source_sections"]):
        raise ValueError("Codigo de seccion invalido")
    pous = [p for p in data["pous"] if p["kind"] in KINDS]
    unique(pous, "POUs")
    requested = {identifier(n).casefold() for n in names} if names else None
    if requested:
        missing = requested - {p["name"].casefold() for p in pous}
        if missing:
            raise ValueError(f"POUs no encontrados: {sorted(missing)}")
        pous = [p for p in pous if p["name"].casefold() in requested]
    if not pous:
        raise ValueError("No hay POUs seleccionados")
    all_structs = data.get("data_types", [])
    unique(all_structs + pous, "tipos y POUs")
    # Include only reachable structures; an unrelated proprietary layout must not
    # prevent exporting an independent function. Never infer missing declarations.
    struct_index = {s["name"].casefold(): s for s in all_structs}
    pending_types = [v["type"] for p in pous for v in p["declarations"] if v["scope"] != "RETURN"]
    pending_types += [p.get("return_type", "") for p in pous if p["kind"] == "FUNCTION"]
    if include_globals:
        pending_types += [v["type"] for v in data.get("variables", []) if v["scope"] == "VAR_GLOBAL"]
    reachable = set()
    while pending_types:
        value = pending_types.pop().strip()
        array = re.fullmatch(r"ARRAY\s*\[([^]]+)\]\s*OF\s*(.+)", value, re.I)
        if array:
            pending_types.append(array[2])
        elif value.casefold() in struct_index and value.casefold() not in reachable:
            reachable.add(value.casefold())
            pending_types.extend(m["type"] for m in struct_index[value.casefold()]["members"])
    structs = [s for s in all_structs if s["name"].casefold() in reachable]
    known = {p["name"].casefold(): "internal" for p in structs + [p for p in pous if p["kind"] == "FUNCTION_BLOCK"]}
    for name in external_types:
        key = identifier(name).casefold()
        if key in known:
            raise ValueError(f"Dependencia externa coincide con declaracion: {name}")
        known[key] = "external"
    dependencies = set()
    root = ET.Element(f"{{{NS}}}Project", schemaVersion="1.0")
    element(root, "FileHeader", companyName="ExtraerSysmac", productName="ExtraerSysmac XML experimental", productVersion="0.1")
    # Fixed timestamp for reproducibility, not a claim about source creation date.
    element(root, "ContentHeader", name="ExtraerSysmac_ST", creationDateTime="1970-01-01T00:00:00Z")
    namespace = element(element(root, "Types"), "GlobalNamespace")
    for struct in structs:
        if struct.get("offset_type") or any(m.get("offset_channel") or m.get("offset_bit") for m in struct["members"]):
            raise ValueError(f"Layout explicito de estructura no soportado: {struct['name']}")
        if not struct["members"]:
            raise ValueError(f"Tipo vacio/no reconstruido: {struct['name']}")
        unique(struct["members"], struct["name"])
        decl = element(namespace, "DataTypeDecl", name=identifier(struct["name"]))
        spec = element(decl, "UserDefinedTypeSpec", **{f"{{{XSI}}}type": "StructTypeSpec"})
        for member in struct["members"]:
            variable(spec, "Member", member, known, dependencies)
    manifest_pous = []
    for pou in pous:
        sections = [s for s in data["source_sections"] if s["pou"].casefold() == pou["name"].casefold()]
        if not sections or any(s["language"] != "ST" for s in sections):
            raise ValueError(f"POU sin cuerpo ST completo: {pou['name']}")
        orders = [s.get("order") for s in sections]
        if any(type(o) is not int for o in orders) or len(set(orders)) != len(orders):
            raise ValueError(f"Orden de secciones ambiguo: {pou['name']}")
        sections.sort(key=lambda s: s["order"])
        declarations = [dict(v) for v in pou["declarations"] if v["scope"] != "RETURN"]
        # POU declarations currently lack address in schema 1; recover it from
        # the parallel variable inventory rather than silently dropping it.
        for declaration in declarations:
            addresses = {v.get("address", "") for v in data["variables"]
                         if v.get("pou", "").casefold() == pou["name"].casefold()
                         and v.get("name", "").casefold() == declaration["name"].casefold()
                         and v.get("scope") == declaration["scope"] and v.get("address")}
            if declaration.get("address"):
                addresses.add(declaration["address"])
            if len(addresses) > 1:
                raise ValueError(f"Direcciones contradictorias: {pou['name']}/{declaration['name']}")
            if addresses:
                declaration["address"] = addresses.pop()
        unique(declarations, pou["name"])
        node = element(namespace, KINDS[pou["kind"]], name=pou["name"])
        if pou["kind"] == "FUNCTION":
            type_ref(node, "ResultType", pou["return_type"], known, dependencies)
        params = [v for v in declarations if v["scope"] in PARAMS]
        if params:
            parameters = element(node, "Parameters")
            for index, v in enumerate(params):
                if v.get("read_only") or (v["scope"] == "VAR_IN_OUT" and v.get("retain")):
                    raise ValueError(f"Atributos de parametro no soportados: {v['name']}")
                group = element(parameters, PARAMS[v["scope"]])
                if v.get("retain"):
                    group.set("retain", "true")
                variable(group, "Variable", v, known, dependencies, orderWithinParamSet=str(index))
        # Schema imposes group order. One list per variable preserves individual attributes.
        for scope in ("VAR_EXTERNAL", "VAR", "VAR_TEMP"):
            for v in declarations:
                if v["scope"] != scope:
                    continue
                if scope == "VAR_EXTERNAL" and (v.get("retain") or v.get("initial_value") or v.get("address")):
                    raise ValueError(f"Atributos externos no soportados: {v['name']}")
                tag = "ExternalVars" if scope == "VAR_EXTERNAL" else "TempVars" if pou["kind"] == "FUNCTION" or scope == "VAR_TEMP" else "Vars"
                if tag == "TempVars" and v.get("retain"):
                    raise ValueError("Variable temporal retentiva no soportada")
                group = element(node, tag)
                if tag == "Vars":
                    group.set("accessSpecifier", "private")
                if v.get("retain"):
                    group.set("retain", "true")
                if v.get("read_only"):
                    group.set("constant", "true")
                variable(group, "Variable", v, known, dependencies)
        unsupported = {v["scope"] for v in declarations} - set(PARAMS) - {"VAR_EXTERNAL", "VAR", "VAR_TEMP"}
        if unsupported:
            raise ValueError(f"Ambitos no soportados en {pou['name']}: {sorted(unsupported)}")
        body = element(element(node, "MainBody"), "BodyContent", **{f"{{{XSI}}}type": "ST"})
        code = "\n".join(s["code"] for s in sections)
        element(body, "ST", code)
        manifest_pous.append({"name": pou["name"], "body_sha256": hashlib.sha256(code.encode()).hexdigest(),
                              "sections": [{k: s.get(k) for k in ("name", "guid", "order", "source_file")} for s in sections]})
    instances = element(root, "Instances")
    globals_ = [v for v in data.get("variables", []) if v["scope"] == "VAR_GLOBAL"]
    if include_globals and globals_:
        unique(globals_, "globales")
        config = element(instances, "Configuration", name="ExtraerSysmac")
        for v in globals_:
            group = element(config, "GlobalVars")
            for key, attr in (("retain", "retain"), ("read_only", "constant")):
                if v.get(key):
                    group.set(attr, "true")
            variable(group, "Variable", v, known, dependencies)
    ET.indent(root)
    xml = ET.tostring(root, encoding="utf-8", xml_declaration=True)
    # ElementTree escapes markup, but rejects neither illegal XML chars nor all bad JSON types.
    ET.fromstring(xml)
    manifest = {"schema_version": 1, "exporter_version": "0.1", "format": "IEC61131-10 Ed.1",
                "namespace": NS, "input_sha256": data.get("input_sha256"),
                "xml_sha256": hashlib.sha256(xml).hexdigest(), "pous": manifest_pous,
                "pous_omitted": [p["name"] for p in data["pous"] if p["kind"] in KINDS and p not in pous],
                "data_types_included": [s["name"] for s in structs],
                "data_types_omitted": [s["name"] for s in all_structs if s not in structs],
                "external_types": sorted(dependencies), "globals_included": include_globals,
                "globals_omitted": 0 if include_globals else len(globals_),
                "xsd_validated": False, "sysmac_import_validated": False,
                "limitations": ["No task/I/O/network/library configuration exported",
                                "ST calls and global references require compilation in target project",
                                "Not a complete project or proof of behavioral equivalence"]}
    return xml, manifest


def validate_xsd(xml_path, schema):
    result = subprocess.run(["powershell.exe", "-NoProfile", "-File", str(Path(__file__).with_name("validate_xml.ps1")),
                             "-Xml", str(xml_path.resolve()), "-Xsd", str(schema.resolve())],
                            capture_output=True, text=True, timeout=60)
    if result.returncode:
        raise ValueError("Validacion XSD fallida: " + result.stdout + result.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("analysis", type=Path)
    parser.add_argument("--output", type=Path, required=True, help="Carpeta nueva del paquete XML")
    parser.add_argument("--pou", action="append", help="Seleccion explicita; repetible")
    parser.add_argument("--external-type", action="append", default=[], help="Tipo/FB ya disponible en destino; repetible")
    parser.add_argument("--include-globals", action="store_true")
    parser.add_argument("--xsd", type=Path, help="Esquema oficial local; validacion .NET")
    args = parser.parse_args()
    try:
        source = analysis_path(args.analysis)
        xml, manifest = build(read_analysis(source), args.pou, args.external_type, args.include_globals)
        manifest["analysis_sha256"] = hashlib.sha256(source.read_bytes()).hexdigest()
        # Never reuse an old package: a failed export cannot leave stale XML looking current.
        args.output.mkdir(parents=True, exist_ok=False)
        candidate = args.output / "Proyecto.pending.xml"
        candidate.write_bytes(xml)
        if args.xsd:
            validate_xsd(candidate, args.xsd)
            manifest["xsd_validated"] = True
            manifest["xsd_sha256"] = hashlib.sha256(args.xsd.read_bytes()).hexdigest()
        (args.output / "Manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        # Final XML name is published only after validation and manifest writing.
        candidate.rename(args.output / "Proyecto.xml")
        print(f"Paquete experimental: {args.output}. Pendiente de importar/compilar en Sysmac.")
        return 0
    except (OSError, ValueError, KeyError, TypeError, ET.ParseError, subprocess.SubprocessError) as error:
        print(f"No se exporto un paquete validado: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
