#!/bin/bash
# Builds dist/Lindero.app. Set SIGN_IDENTITY to use a certificate instead of an
# ad hoc signature; macOS then keeps the Accessibility permission across builds.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build-engine.sh
swift build -c release --product Lindero

app=dist/Lindero.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Lindero" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
/usr/bin/python3 scripts/strings.py compile "$app/Contents/Resources"
plutil -lint -s "$app/Contents/Info.plist"
strip -x "$app/Contents/MacOS/Lindero"
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
echo "Built $app"
