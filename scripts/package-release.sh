#!/bin/bash
# Packs the app for a GitHub release, in dist/release. Nothing is uploaded.
set -euo pipefail
cd "$(dirname "$0")/.."

out=dist/release
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
name="Slidewise-$version.zip"

mkdir -p "$out"
rm -f "$out"/Slidewise-*.zip "$out"/Slidewise-*.zip.sha256
scripts/build-app.sh "$out/Slidewise.app"

# A personal path in the app would be published with it.
if strings -a "$out/Slidewise.app/Contents/MacOS/Slidewise" | grep -F "$HOME"; then
    echo "The app contains paths of this Mac" >&2
    exit 1
fi

ditto -c -k --keepParent "$out/Slidewise.app" "$out/$name"
(cd "$out" && shasum -a 256 "$name" | tee "$name.sha256")
echo "Packed $out/$name"
