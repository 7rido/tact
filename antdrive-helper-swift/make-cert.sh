#!/bin/sh
# Create a self-signed code-signing identity "Antdrive Local Signing" in the login keychain,
# so build.sh signs every rebuild with the same identity and macOS keeps the helper's
# Accessibility / Screen Recording / Input Monitoring grants across rebuilds.
# (An ad-hoc signature's identity is its cdhash, which changes on every build.)
#
# Remove it again with:
#   security delete-identity -c "Antdrive Local Signing" ~/Library/Keychains/login.keychain-db
set -eu
NAME="Antdrive Local Signing"
KC="$HOME/Library/Keychains/login.keychain-db"

# Without -v: an untrusted self-signed certificate is not listed as "valid", but codesign can use it.
if security find-identity -p codesigning "$KC" | grep -q "$NAME"; then
    echo "\"$NAME\" is already in the login keychain"
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cert.cnf" \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
PASS="$(openssl rand -hex 16)"
# macOS's importer needs the classic PKCS#12 algorithms; add -legacy on OpenSSL 3.
LEGACY=""
openssl version | grep -q "^OpenSSL 3" && LEGACY="-legacy"
openssl pkcs12 -export $LEGACY -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
    -out "$TMP/id.p12" -passout "pass:$PASS"
security import "$TMP/id.p12" -k "$KC" -P "$PASS" -T /usr/bin/codesign
echo "added \"$NAME\" to the login keychain"
security find-identity -p codesigning "$KC" | grep "$NAME"
