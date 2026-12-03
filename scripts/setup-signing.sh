#!/bin/bash
# One-time: create a self-signed code-signing identity "Rem Local Dev" in a dedicated keychain.
# Why: macOS ties Accessibility (TCC) and Keychain permissions to the app's signature. Ad-hoc
# signatures change on every build, so permissions would reset after each rebuild. A stable
# self-signed identity keeps them across rebuilds. Nothing is added to the login keychain.
# Undo: security delete-keychain rem-dev.keychain
set -euo pipefail

NAME="Rem Local Dev"
KC_NAME="rem-dev.keychain"
KC_PATH="$HOME/Library/Keychains/rem-dev.keychain-db"
KC_PW="rem-dev"   # only protects this local self-signed dev cert

if security find-identity -p codesigning "$KC_PATH" 2>/dev/null | grep -q "$NAME"; then
  echo "identity already exists in $KC_PATH"; exit 0
fi

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cfg" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cfg" \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
P12_PW=$(openssl rand -hex 16)
openssl pkcs12 -export -legacy -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
  -out "$TMP/id.p12" -passout "pass:$P12_PW" 2>/dev/null

[ -f "$KC_PATH" ] || security create-keychain -p "$KC_PW" "$KC_NAME"
security set-keychain-settings "$KC_NAME"            # no auto-lock
security unlock-keychain -p "$KC_PW" "$KC_NAME"
security import "$TMP/id.p12" -k "$KC_PATH" -P "$P12_PW" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KC_PW" "$KC_PATH" >/dev/null

# add to the user search list (keep existing keychains first)
EXISTING=$(security list-keychains -d user | sed -E 's/^[[:space:]]*"(.*)"$/\1/')
if ! grep -qF "$KC_PATH" <<<"$EXISTING"; then
  # shellcheck disable=SC2086
  security list-keychains -d user -s $EXISTING "$KC_PATH"
fi
security find-identity -p codesigning "$KC_PATH"
