#!/usr/bin/env python3
"""Übersetzt po/*.po in gettext-Sprachdateien (.mo), ohne dass msgfmt installiert sein muss.

Aufruf: build-locale.py <zielordner> <domain>
Ergebnis: <zielordner>/<sprache>/LC_MESSAGES/<domain>.mo

Unterstützt msgid/msgstr, auch mehrzeilig. Kontexte (msgctxt) und Pluralformen nutzt LightMon nicht.
"""
import ast
import struct
import sys
from pathlib import Path


def parse_po(path):
    messages = {}
    current = {}
    key = None

    def finish():
        if "msgid" in current and current.get("msgstr"):
            messages[current["msgid"]] = current["msgstr"]
        current.clear()

    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        word, _, rest = line.partition(" ")
        if word in ("msgid", "msgstr"):
            if word == "msgid":
                finish()
            key = word
            current[key] = ast.literal_eval(rest)
        elif line.startswith('"') and key:
            current[key] += ast.literal_eval(line)
        else:
            raise SystemExit(f"{path}:{number}: nicht unterstützt: {line}")
    finish()
    return messages


def write_mo(messages, path):
    # gettext sucht binär, die Einträge müssen nach msgid (als Bytes) sortiert sein
    entries = sorted((k.encode("utf-8"), v.encode("utf-8")) for k, v in messages.items())
    count = len(entries)
    ids_table = 28
    strs_table = ids_table + 8 * count
    offset = strs_table + 8 * count
    tables = [b"", b""]
    data = b""
    for column in (0, 1):
        for entry in entries:
            tables[column] += struct.pack("<II", len(entry[column]), offset + len(data))
            data += entry[column] + b"\0"
    header = struct.pack("<7I", 0x950412DE, 0, count, ids_table, strs_table, 0, offset)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(header + tables[0] + tables[1] + data)


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    target, domain = Path(sys.argv[1]), sys.argv[2]
    po_dir = Path(__file__).resolve().parent.parent / "po"
    for po in sorted(po_dir.glob("*.po")):
        write_mo(parse_po(po), target / po.stem / "LC_MESSAGES" / f"{domain}.mo")


if __name__ == "__main__":
    main()
