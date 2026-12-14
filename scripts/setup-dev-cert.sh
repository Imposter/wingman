#!/bin/bash
# One-time local setup: creates a self-signed "Wingman Development" code-signing identity.
#
# Signing every local build with the same certificate gives the app a stable code identity,
# so macOS remembers the Accessibility permission across rebuilds (ad-hoc signatures
# change on every build, which makes macOS ask again each time).
#
# The identity lives in its own keychain (~/Library/Keychains/wingman-dev.keychain-db)
# so your login keychain is never touched and builds never prompt for a password.
# Run with --force to recreate it, or --remove to delete it.
set -euo pipefail

CERT_NAME="Wingman Development"
BUNDLE_ID="app.wingman.Wingman"
KEYCHAIN="$HOME/Library/Keychains/wingman-dev.keychain-db"
CONFIG_DIR="$HOME/.config/wingman"
PASSWORD_FILE="$CONFIG_DIR/dev-keychain-password"

remove() {
  security delete-keychain "$KEYCHAIN" 2>/dev/null || true
  rm -f "$PASSWORD_FILE"
}

identity_hash() {
  [ -f "$KEYCHAIN" ] && [ -f "$PASSWORD_FILE" ] || return 1
  security unlock-keychain -p "$(cat "$PASSWORD_FILE")" "$KEYCHAIN" 2>/dev/null || return 1
  security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null \
    | awk -v name="\"$CERT_NAME\"" 'index($0, name) { print $2; exit }'
}

case "${1:-}" in
  --remove) remove; echo "Removed the $CERT_NAME identity."; exit 0 ;;
  --force) remove ;;
  --print-identity)
    # Used by build.sh: prints the SHA-1 of the identity, or fails if it isn't set up.
    hash=$(identity_hash) && [ -n "$hash" ] && echo "$hash" || exit 1
    exit 0 ;;
esac

if hash=$(identity_hash) && [ -n "$hash" ]; then
  echo "✓ $CERT_NAME identity already set up ($hash)"
  exit 0
fi

echo "→ Creating self-signed code-signing identity \"$CERT_NAME\"…"
remove
mkdir -p "$CONFIG_DIR"
chmod 700 "$CONFIG_DIR"
umask 077
openssl rand -base64 24 > "$PASSWORD_FILE"
PASSWORD="$(cat "$PASSWORD_FILE")"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.cnf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $CERT_NAME
O = Wingman Local Development
[ ext ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 \
  -config "$WORK/cert.cnf" -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -name "$CERT_NAME" -passout pass:"$PASSWORD" -out "$WORK/identity.p12"

security create-keychain -p "$PASSWORD" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN"            # never auto-lock
security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASSWORD" -T /usr/bin/codesign >/dev/null
# Allow codesign to use the key without a GUI prompt.
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PASSWORD" "$KEYCHAIN" >/dev/null

hash=$(identity_hash)
[ -n "$hash" ] || { echo "✗ Failed to create the signing identity" >&2; exit 1; }
echo "✓ Created $CERT_NAME ($hash) in $KEYCHAIN"

# Forget any Accessibility grant tied to old ad-hoc builds of Wingman (this app only),
# so System Settings shows a single, current entry to switch on.
tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true
echo "  Grant Accessibility once more after this build — it will then persist across rebuilds."
