#!/bin/bash
# Creates a self-signed certificate for local builds in the login keychain, so
# that macOS recognizes every build as the same application and keeps its
# Accessibility permission. It is not trusted for anything else, and it does not
# replace a Developer ID for distribution.
set -euo pipefail

name="Slidewise Local Signing"
keychain="$(security default-keychain -d user | tr -d ' "')"

if security find-certificate -c "$name" "$keychain" >/dev/null 2>&1; then
    echo "“$name” already exists"
    exit 0
fi

umask 077
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cat >"$work/request.conf" <<CONF
[req]
distinguished_name = name
x509_extensions = extensions
prompt = no
[name]
CN = $name
[extensions]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CONF

/usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 3650 \
    -config "$work/request.conf" -keyout "$work/key.pem" -out "$work/certificate.pem" 2>/dev/null
/usr/bin/openssl rand -hex 24 >"$work/password"
/usr/bin/openssl pkcs12 -export -name "$name" -inkey "$work/key.pem" \
    -in "$work/certificate.pem" -out "$work/identity.p12" -passout "file:$work/password"
# Only codesign may use the key, and it cannot be exported.
security import "$work/identity.p12" -k "$keychain" -f pkcs12 -x \
    -P "$(cat "$work/password")" -T /usr/bin/codesign >/dev/null
echo "Created “$name” in $keychain"
