#!/bin/bash
# Creates the certificate Ringan releases are signed with. Run it ONCE, ever.
#
# Why: macOS remembers what a user allowed (for example access to Downloads) per signature. Signing every
# release with this same certificate keeps those permissions across updates. It is self-signed, so it does
# not replace Apple's Developer ID: Gatekeeper still asks users to click "Open Anyway" the first time.
#
# What it does:
#   1. makes a private key and a code-signing certificate valid for 20 years,
#   2. bundles them into a password-protected .p12 file,
#   3. imports that into your login keychain, so scripts/build-release.sh can sign on this Mac,
#   4. writes a base64 copy of the .p12 for the GitHub secret the release pipeline uses.
#
# Usage: scripts/make-signing-certificate.sh [output folder]   (default: ~/Documents/Ringan Signing)
#
# Keep the output folder private and backed up (for example in a password manager). Never commit it.
# If it is lost, a new certificate makes macOS ask every user for their permissions again once.

set -euo pipefail

NAME="Ringan Release Signing"
OUT="${1:-$HOME/Documents/Ringan Signing}"
OPENSSL=/usr/bin/openssl   # macOS's LibreSSL writes a .p12 that `security import` can read

if security find-identity -p codesigning | grep -q "\"$NAME\""; then
    echo "A certificate named \"$NAME\" is already in your keychain. Nothing to do."
    echo "(To start over, delete it in Keychain Access first. Existing users would be asked for permissions again.)"
    exit 1
fi
if [ -e "$OUT/ringan-signing.p12" ]; then
    echo "$OUT/ringan-signing.p12 already exists. Refusing to overwrite it."
    exit 1
fi

mkdir -p "$OUT"
chmod 700 "$OUT"

read -r -s -p "Choose a password for the .p12 file (you'll paste it into GitHub later): " P12_PASSWORD
echo
read -r -s -p "Type it again: " P12_CONFIRM
echo
if [ "$P12_PASSWORD" != "$P12_CONFIRM" ] || [ -z "$P12_PASSWORD" ]; then
    echo "The passwords don't match, or are empty."
    exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.cnf" <<EOF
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
subjectKeyIdentifier = hash
EOF

"$OPENSSL" req -x509 -newkey rsa:3072 -sha256 -days 7300 -nodes \
    -config "$WORK/cert.cnf" -keyout "$WORK/key.pem" -out "$OUT/ringan-signing.cer" 2>/dev/null
"$OPENSSL" pkcs12 -export -inkey "$WORK/key.pem" -in "$OUT/ringan-signing.cer" \
    -name "$NAME" -out "$OUT/ringan-signing.p12" -passout "pass:$P12_PASSWORD"
chmod 600 "$OUT/ringan-signing.p12"
base64 -i "$OUT/ringan-signing.p12" -o "$OUT/ringan-signing.p12.base64.txt"
chmod 600 "$OUT/ringan-signing.p12.base64.txt"

# Let codesign use the key without a password prompt every time.
security import "$OUT/ringan-signing.p12" -k "$HOME/Library/Keychains/login.keychain-db" \
    -P "$P12_PASSWORD" -T /usr/bin/codesign

echo
echo "Done. \"$NAME\" is in your login keychain."
echo "Files in $OUT:"
echo "  ringan-signing.p12             the certificate and its private key (keep secret, back it up)"
echo "  ringan-signing.p12.base64.txt  paste into the GitHub secret SIGNING_P12_BASE64"
echo "  ringan-signing.cer             the public certificate only (safe to share)"
echo "The .p12 password goes into the GitHub secret SIGNING_P12_PASSWORD."
