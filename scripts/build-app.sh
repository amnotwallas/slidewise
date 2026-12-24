#!/bin/bash
# Builds dist/Slidewise.app, or the path given. It is signed with SIGN_IDENTITY
# if it is set, else with the certificate of create-signing-identity.sh if it
# exists, else ad hoc. With a certificate, macOS keeps the Accessibility
# permission across builds.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build-engine.sh
swift build -c release --product Slidewise

app=${1:-dist/Slidewise.app}
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Slidewise" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
/usr/bin/python3 scripts/strings.py compile "$app/Contents/Resources"
plutil -lint -s "$app/Contents/Info.plist"
strip -x "$app/Contents/MacOS/Slidewise"
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="Slidewise Local Signing"
    security find-certificate -c "$SIGN_IDENTITY" >/dev/null 2>&1 || SIGN_IDENTITY="-"
fi
codesign --force --options runtime --sign "$SIGN_IDENTITY" "$app"
codesign --verify --strict "$app"
echo "Built $app"
