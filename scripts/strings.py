#!/usr/bin/env python3
"""Compiles and checks Resources/Localizable.xcstrings without Xcode.

  strings.py compile OUTPUT_DIR   writes <language>.lproj/Localizable.strings
  strings.py check < KEYS         compares the catalog with extracted keys
                                  (see extract-strings.sh)
"""
import json
import pathlib
import plistlib
import re
import sys

CATALOG = pathlib.Path(__file__).parent.parent / "Resources" / "Localizable.xcstrings"
PLACEHOLDER = re.compile(r"%(?:\d+\$)?(?:lld|@|lf|%)")


def load():
    catalog = json.loads(CATALOG.read_text(encoding="utf-8"))
    source = catalog["sourceLanguage"]
    tables, languages = {}, {source}
    for entry in catalog["strings"].values():
        languages.update(entry.get("localizations", {}))
    for language in languages:
        table = tables[language] = {}
        for key, entry in catalog["strings"].items():
            localization = entry.get("localizations", {}).get(language)
            if localization is None:
                # A missing translation falls back to the English source.
                table[key] = key
                continue
            if "stringUnit" not in localization:
                sys.exit(f"Variations are not supported by this script: {key!r}")
            table[key] = localization["stringUnit"]["value"]
    return catalog, source, tables


def compile_catalog(output):
    _, _, tables = load()
    for language, table in tables.items():
        folder = pathlib.Path(output) / f"{language}.lproj"
        folder.mkdir(parents=True, exist_ok=True)
        with open(folder / "Localizable.strings", "wb") as file:
            plistlib.dump(table, file, fmt=plistlib.FMT_BINARY)


def check():
    catalog, source, tables = load()
    used = {json.loads(line) for line in sys.stdin if line.strip()}
    if not used:
        sys.exit("No keys were received")
    problems = [f"not in the catalog: {key!r}" for key in sorted(used - set(catalog["strings"]))]
    problems += [f"unused: {key!r}" for key in sorted(set(catalog["strings"]) - used)]
    for language in tables:
        if language == source:
            continue
        for key, entry in catalog["strings"].items():
            unit = entry.get("localizations", {}).get(language, {}).get("stringUnit")
            if not unit or unit["state"] != "translated" or not unit["value"]:
                problems.append(f"{language}: missing {key!r}")
            elif sorted(PLACEHOLDER.findall(key)) != sorted(PLACEHOLDER.findall(unit["value"])):
                problems.append(f"{language}: placeholders differ in {key!r}")
    print("\n".join(problems) or f"{len(used)} keys, languages: {', '.join(sorted(tables))}")
    sys.exit(bool(problems))


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "compile":
        compile_catalog(sys.argv[2])
    elif sys.argv[1:] == ["check"]:
        check()
    else:
        sys.exit(__doc__)
