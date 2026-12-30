"""Descarga opcional del XSD oficial. No instala dependencias ni incorpora el XSD al repositorio."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import urllib.request
import zipfile

URL = "https://www.plcopen.org/download_file/view/0df46fd9-5dc4-40a9-9bcf-bee135b1c253/"
NAME = "IEC61131_10_Ed1_0.xsd"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="Carpeta nueva")
    args = parser.parse_args()
    if args.output.exists():
        parser.error("Usar una carpeta nueva para conservar la procedencia")
    with urllib.request.urlopen(URL, timeout=30) as response:
        archive = response.read(2 * 1024 * 1024 + 1)
    if len(archive) > 2 * 1024 * 1024:
        parser.error("Descarga excede el limite de 2 MiB")
    with zipfile.ZipFile(io.BytesIO(archive)) as zipped:
        if zipped.getinfo(NAME).file_size > 2 * 1024 * 1024:
            parser.error("XSD excede el limite de 2 MiB")
        schema = zipped.read(NAME)
    args.output.mkdir(parents=True, exist_ok=False)
    (args.output / NAME).write_bytes(schema)
    (args.output / "Source.json").write_text(json.dumps({
        "url": URL, "archive_sha256": hashlib.sha256(archive).hexdigest(),
        "schema_sha256": hashlib.sha256(schema).hexdigest(),
        "license_notice": "IEC Code Components: revisar https://www.iec.ch/CCv1 y pagina PLCopen antes de redistribuir"
    }, indent=2) + "\n", encoding="utf-8")
    print(args.output / NAME)


if __name__ == "__main__":
    main()
