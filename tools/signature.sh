#!/bin/bash
# Makes a certificate for signing Hogwatch on this Mac, once. With the same signature every time macOS keeps
# the permission "Input Monitoring" after an update. The key stays in the login keychain; no trust is added
# to the system, so the certificate means nothing to other programs and other Macs.
set -euo pipefail
NAME="Hogwatch Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then echo "Already there: $NAME"; exit 0; fi
umask 077
DIR=$(mktemp -d)
trap 'rm -rf "$DIR"' EXIT
cat > "$DIR/c.cnf" <<C
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
C
/usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 3650 -config "$DIR/c.cnf" -keyout "$DIR/k.pem" -out "$DIR/c.pem" 2>/dev/null
# Lives for a second, only to carry the pair into the keychain.
export HOG_PASS=$(/usr/bin/openssl rand -hex 24)
/usr/bin/openssl pkcs12 -export -inkey "$DIR/k.pem" -in "$DIR/c.pem" -name "$NAME" -out "$DIR/i.p12" -passout env:HOG_PASS
security import "$DIR/i.p12" -k "$KEYCHAIN" -P "$HOG_PASS" -T /usr/bin/codesign >/dev/null
echo "Made: $NAME"
