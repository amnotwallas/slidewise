#!/bin/bash
# Prints every localizable key used by the interface, one JSON string per line.
# The compiler itself extracts them, so nothing depends on text matching.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build >/dev/null
build=$(swift build --show-bin-path)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
root=$PWD
sources=()
while IFS= read -r file; do sources+=("$root/$file"); done < <(find Sources/Slidewise -name '*.swift')

cd "$work"
swiftc -c -Onone -swift-version 6 -target arm64-apple-macosx14.0 \
    -sdk "$(xcrun --show-sdk-path)" -module-name Slidewise -I "$build/Modules" \
    -Xcc "-fmodule-map-file=$build/CMultitouch.build/module.modulemap" \
    -Xcc "-fmodule-map-file=$build/CSlidewiseEngine.build/module.modulemap" \
    -emit-localized-strings -emit-localized-strings-path "$work" "${sources[@]}"
/usr/bin/python3 - "$work" <<'PY'
import glob, json, sys
keys = set()
for path in glob.glob(sys.argv[1] + "/*.stringsdata"):
    for entries in json.load(open(path))["tables"].values():
        keys.update(entry["key"] for entry in entries)
for key in sorted(keys):
    print(json.dumps(key, ensure_ascii=False))
PY
