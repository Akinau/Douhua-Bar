#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="Douhua Bar Local Dev"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning 2>/dev/null | grep -q "\"$CERT_NAME\""; then
    echo "✔ Stable code signing certificate '$CERT_NAME' is already installed and valid."
    exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/cert.cfg" << EOF
[ req ]
default_bits       = 2048
distinguished_name = req_dn
x509_extensions    = codesign_ext
prompt             = no

[ req_dn ]
CN = $CERT_NAME

[ codesign_ext ]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
EOF

echo "▶ Generating 10-year local Code Signing certificate: $CERT_NAME..."
openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$TMP_DIR/key.pem" \
    -out "$TMP_DIR/cert.pem" \
    -days 3650 \
    -config "$TMP_DIR/cert.cfg" >/dev/null 2>&1

PKCS12_EXTRA_FLAGS=()
if openssl version 2>/dev/null | grep -qi "OpenSSL 3"; then
    PKCS12_EXTRA_FLAGS+=(-legacy)
fi

openssl pkcs12 -export \
    -inkey "$TMP_DIR/key.pem" \
    -in "$TMP_DIR/cert.pem" \
    -out "$TMP_DIR/cert.p12" \
    -passout pass:douhuabar \
    "${PKCS12_EXTRA_FLAGS[@]}" >/dev/null 2>&1

echo "▶ Importing certificate into login Keychain (may prompt for macOS login password to trust for Code Signing)..."
security import "$TMP_DIR/cert.p12" -k "$KEYCHAIN" -P douhuabar -T /usr/bin/codesign >/dev/null
security add-trusted-cert -p codeSign -k "$KEYCHAIN" "$TMP_DIR/cert.pem"

echo "▶ Verifying codesigning identity..."
security find-identity -v -p codesigning | grep "$CERT_NAME"
echo "✔ Done! Every future build of Douhua Bar will now use '$CERT_NAME' and keep macOS Accessibility & Screen Recording permissions permanently across updates."
