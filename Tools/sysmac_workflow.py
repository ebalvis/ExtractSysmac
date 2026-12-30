"""Comparacion y analisis de exportaciones Sysmac. Solo biblioteca estandar Python 3.

No modifica proyectos .smc2 ni controla/descarga al PLC.
"""
import argparse
from collections import Counter
import difflib
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import time


def analysis_path(path):
    path = Path(path)
    if path.is_dir():
        direct = path / "Proyecto.json"
        return direct if direct.is_file() else path / "Analisis/Proyecto.json"
    return path


def read_analysis(path):
    data = json.loads(analysis_path(path).read_text(encoding="utf-8-sig"))
    if not isinstance(data, dict) or data.get("schema_version") != 1:
        raise ValueError("Version de esquema no soportada")
    return data


def indexed(items, fields):
    """Mantiene ocurrencias repetidas; nunca sobrescribe items con una misma clave."""
    result = {}
    seen = Counter()
    for item in items:
        key = tuple(item.get(field, "") for field in fields)
        seen[key] += 1
        result[(*key, seen[key])] = item
    return result


def compare(before, after):
    sections_before = indexed(before["source_sections"], ("pou", "name", "language"))
    sections_after = indexed(after["source_sections"], ("pou", "name", "language"))
    declarations_before = indexed(before["variables"], ("pou", "scope", "name"))
    declarations_after = indexed(after["variables"], ("pou", "scope", "name"))
    changes = {"sections_added": [], "sections_removed": [], "sections_changed": [],
               "variables_added": [], "variables_removed": [], "variables_changed": []}
    for label, old, new, content in (
        ("sections", sections_before, sections_after, ("code",)),
        ("variables", declarations_before, declarations_after,
         ("type", "address", "initial_value", "retain", "read_only", "comment")),
    ):
        for key in sorted(new.keys() - old.keys()):
            changes[label + "_added"].append(new[key])
        for key in sorted(old.keys() - new.keys()):
            changes[label + "_removed"].append(old[key])
        for key in sorted(old.keys() & new.keys()):
            fields = [field for field in content if old[key].get(field) != new[key].get(field)]
            if fields:
                changes[label + "_changed"].append({"before": old[key], "after": new[key], "fields": fields})
    # Los pines no tienen GUID estable entre exportaciones: comparar como multiconjunto.
    pin_fields = ("section", "block", "instance", "pin", "direction", "type", "expression")
    pins_before = Counter(tuple(c.get(f, "") for f in pin_fields) for c in before["fb_connections"])
    pins_after = Counter(tuple(c.get(f, "") for f in pin_fields) for c in after["fb_connections"])
    changes["fb_pins_added"] = [dict(zip(pin_fields, pin)) for pin in sorted((pins_after - pins_before).elements())]
    changes["fb_pins_removed"] = [dict(zip(pin_fields, pin)) for pin in sorted((pins_before - pins_after).elements())]
    types_before = {item["name"]: item for item in before["data_types"]}
    types_after = {item["name"]: item for item in after["data_types"]}
    changes["data_types_added"] = [types_after[n] for n in sorted(types_after.keys() - types_before.keys())]
    changes["data_types_removed"] = [types_before[n] for n in sorted(types_before.keys() - types_after.keys())]
    changes["data_types_changed"] = [{"before": types_before[n], "after": types_after[n]}
                                     for n in sorted(types_before.keys() & types_after.keys())
                                     if types_before[n] != types_after[n]]
    changes["plc_changed"] = before.get("plc") != after.get("plc")
    return {"schema_version": 1, "before_sha256": before["input_sha256"],
            "after_sha256": after["input_sha256"],
            "extraction_warnings": {"before": before["extraction_warnings"], "after": after["extraction_warnings"]},
            "changes": changes}


def markdown_diff(data):
    changes = data["changes"]
    lines = ["# Comparacion de proyectos Sysmac", "",
             f"Anterior: `{data['before_sha256']}`.  ", f"Actual: `{data['after_sha256']}`.", "",
             "Comparacion textual y de declaraciones. No demuestra equivalencia funcional.",
             "Se emparejan secciones por POU, nombre, lenguaje y ocurrencia; renombrados aparecen como altas/bajas.", ""]
    if any(data["extraction_warnings"].values()):
        lines += ["**Hay avisos de extraccion. La comparacion puede ser incompleta.**", ""]
    for name, values in changes.items():
        lines.append(f"- {name}: {int(values) if isinstance(values, bool) else len(values)}")
    for change in changes["sections_changed"]:
        old, new = change["before"], change["after"]
        lines += ["", f"## {new['pou']} / {new['name']} ({new['language']})", ""]
        # La logica Ladder completa esta en el JSON, no es adecuada para un diff de una sola linea gigante.
        if new["language"] == "Ladder/FBD":
            lines += ["Cambio en el JSON de Ladder/FBD. Revisar pines en Comparacion.json y comparar la logica en Sysmac Studio."]
            continue
        diff = list(difflib.unified_diff(old["code"].splitlines(), new["code"].splitlines(),
                                         fromfile="anterior", tofile="actual", lineterm=""))
        lines += ["````diff", *diff[:500], "````"]
        if len(diff) > 500:
            lines += ["Diff truncado a 500 lineas. Los cuerpos completos estan en Comparacion.json."]
    return "\n".join(lines) + "\n"


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            sha.update(chunk)
    return sha.hexdigest()


def watch(args):
    folder = args.folder.resolve()
    executable = args.exe.resolve()
    output = args.output.resolve()
    if not folder.is_dir() or not executable.is_file():
        raise ValueError("La carpeta vigilada y el ejecutable deben existir")
    observed, processed, retries = {}, {}, {}
    engine_hash = digest(executable)
    failures = False
    print(f"Vigilando {folder}. Exporta el proyecto .smc2 desde Sysmac Studio. Ctrl+C para terminar.", flush=True)
    while True:
        for source in sorted(folder.glob("*.smc2")):
            try:
                state = (source.stat().st_size, source.stat().st_mtime_ns)
                last = observed.get(source)
                if last is None or last[0] != state:
                    observed[source] = (state, time.monotonic())
                    continue
                if time.monotonic() - last[1] < args.stable_seconds:
                    continue
                fingerprint = digest(source)
                if fingerprint == processed.get(source):
                    continue
                target = output / source.stem
                # Si la misma exportacion ya esta analizada, mantener silencio incluso tras reiniciar.
                previous = target / "Analisis/Proyecto.json"
                cache_path = target / "Analisis/Watcher.json"
                saved, cache = {}, {}
                if previous.is_file() and cache_path.is_file() and source not in retries:
                    try:
                        saved = read_analysis(previous)
                        cache = json.loads(cache_path.read_text(encoding="utf-8"))
                        if not isinstance(cache, dict):
                            cache = {}
                    except (OSError, ValueError):
                        pass  # Una cache danada se regenera, no impide analizar.
                    if (saved.get("input_sha256") == fingerprint and
                            cache.get("input_sha256") == fingerprint and
                            cache.get("extractor_sha256") == engine_hash):
                        processed[source] = fingerprint
                        continue
                if time.monotonic() < retries.get(source, 0):
                    continue
                print(f"Analizando {source.name}...", flush=True)
                result = subprocess.run([str(executable), str(source), "-o", str(target), "-strict", "-q"],
                                        capture_output=True, timeout=120)
                # Preservar la codificacion de la consola Delphi al reenviar la salida.
                sys.stdout.buffer.write(result.stdout)
                sys.stdout.buffer.flush()
                if result.returncode in (0, 2) and digest(source) == fingerprint:
                    cache_path.write_text(json.dumps({"input_sha256": fingerprint,
                                                      "extractor_sha256": engine_hash}), encoding="utf-8")
                    processed[source] = fingerprint
                    retries.pop(source, None)
                    print(f"Informe: {target / 'Analisis/Informe_Analisis.md'}", flush=True)
                else:
                    failures = True
                    retries[source] = time.monotonic() + 5
                    print(f"Extraccion incompleta o fallida ({result.returncode}); se reintentara.", flush=True)
            except (OSError, ValueError, subprocess.TimeoutExpired) as error:
                failures = True
                retries[source] = time.monotonic() + 5
                print(f"No se pudo analizar {source.name}: {error}", file=sys.stderr, flush=True)
        if args.once:
            # --once espera el periodo de estabilidad y recorre la carpeta una segunda vez.
            if observed and any(time.monotonic() - state[1] < args.stable_seconds for state in observed.values()):
                time.sleep(args.stable_seconds)
                continue
            return 1 if failures else 0
        time.sleep(args.interval)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    diff = commands.add_parser("compare", help="Comparar dos Proyecto.json o carpetas de salida")
    diff.add_argument("before", type=Path)
    diff.add_argument("after", type=Path)
    diff.add_argument("--output", type=Path, required=True)
    monitor = commands.add_parser("watch", help="Analizar exportaciones .smc2 cuando dejan de cambiar")
    monitor.add_argument("folder", type=Path)
    monitor.add_argument("--exe", type=Path, required=True)
    monitor.add_argument("--output", type=Path, required=True)
    monitor.add_argument("--interval", type=float, default=2)
    monitor.add_argument("--stable-seconds", type=float, default=3)
    monitor.add_argument("--once", action="store_true", help="Analizar los archivos actuales y salir")
    args = parser.parse_args()
    try:
        if args.command == "compare":
            data = compare(read_analysis(args.before), read_analysis(args.after))
            args.output.mkdir(parents=True, exist_ok=True)
            (args.output / "Comparacion.json").write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
            (args.output / "Comparacion.md").write_text(markdown_diff(data), encoding="utf-8")
            print(args.output / "Comparacion.md")
            return 0
        if args.interval <= 0 or args.stable_seconds <= 0:
            parser.error("Los intervalos deben ser positivos")
        return watch(args)
    except KeyboardInterrupt:
        return 0
    except (OSError, ValueError, KeyError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
