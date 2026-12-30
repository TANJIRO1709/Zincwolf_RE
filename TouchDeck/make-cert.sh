#!/bin/zsh
# Optional, run once: makes a local code-signing certificate so macOS keeps
# TouchDeck's Accessibility permission when you rebuild the app.
# macOS asks for your password once, to trust the certificate for code signing.
set -euo pipefail
NAME="TouchDeck Local Signing"

if security find-identity -v -p codesigning | grep -q "$NAME"; then
  echo "\"$NAME\" already exists and is trusted. Nothing to do."
  exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name=dn
prompt=no
x509_extensions=ext
[dn]
CN=$NAME
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
EOF

openssl req -x509 -newkey rsa:2048 -nodes -keyout "$TMP/key.pem" -out "$TMP/cert.pem" \
  -days 3650 -config "$TMP/cert.cnf" 2>/dev/null
PASS=$(openssl rand -hex 12)
openssl pkcs12 -export -legacy -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" \
  -passout "pass:$PASS" 2>/dev/null \
  || openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" -passout "pass:$PASS"

KEYCHAIN=~/Library/Keychains/login.keychain-db
security import "$TMP/id.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
echo "Trusting the certificate for code signing (macOS will ask for your password)..."
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"

if security find-identity -v -p codesigning | grep -q "$NAME"; then
  echo "Done. Run ./build.sh --install, then allow TouchDeck in Privacy & Security one last time."
else
  echo "The certificate was added but isn't trusted yet. Check Keychain Access > login > Certificates."
  exit 1
fi
