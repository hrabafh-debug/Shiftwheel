#!/bin/zsh
# Creates a local self-signed code-signing identity "Shiftwheel Local Signing" in the login keychain.
# A stable signing identity keeps the Accessibility (TCC) grant valid across rebuilds.
# macOS shows one authorization dialog when the certificate is trusted for code signing – confirm it yourself.
set -euo pipefail

NAME="Shiftwheel Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
OPENSSL=/usr/bin/openssl   # system LibreSSL: its PKCS#12 output is importable by `security`

if security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
    echo "Identity \"$NAME\" already exists – nothing to do."
    exit 0
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.cnf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
[ ext ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" 2>/dev/null

# Throwaway transport password for the temporary .p12 file only (deleted on exit).
TRANSPORT=$("$OPENSSL" rand -hex 16)
"$OPENSSL" pkcs12 -export -name "$NAME" -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -out "$WORK/identity.p12" -passout "pass:$TRANSPORT"

security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$TRANSPORT" -T /usr/bin/codesign
echo "Trusting the certificate for code signing only (macOS will ask you to confirm)…"
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$WORK/cert.pem"

security find-identity -v -p codesigning | grep "\"$NAME\""
echo "Done. Rebuild with: make run"
