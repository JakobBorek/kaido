#!/bin/bash
# Creates the self-signed identity "Wingsuit Local Development" once. macOS ties permissions to the
# signature, so signing every build with the same identity keeps them across rebuilds.
#
# The identity lives in its own keychain file, whose random password is kept in the login keychain.
# That way codesign never needs a prompt, and nothing else in the login keychain is touched. The
# keychain isn't added to the search list.
source "$(dirname "$0")/lib.sh"

NAME="Wingsuit Local Development"
KEYCHAIN="$HOME/Library/Keychains/wingsuit-development.keychain-db"
SERVICE="dev.wingsuit.codesign"

if [[ -f "$KEYCHAIN" ]] && security find-generic-password -s "$SERVICE" -w >/dev/null 2>&1; then
  say "Signing identity already exists"
  exit 0
fi
[[ ! -f "$KEYCHAIN" ]] || fail "$KEYCHAIN exists but its password is missing. Move it away and run this again."

work="$(mktemp -d "${TMPDIR:-/tmp}/wingsuit-sign.XXXXXX")"
trap 'rm -rf "$work"' EXIT
password="$(openssl rand -hex 24)"

cat >"$work/cert.conf" <<CONF
[req]
distinguished_name = name
x509_extensions = extensions
prompt = no
[name]
CN = $NAME
[extensions]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
CONF
openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$work/cert.conf" \
  -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
P12_PASSWORD="$password" openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" \
  -name "$NAME" -out "$work/identity.p12" -passout env:P12_PASSWORD

# Commands go through stdin so the password never shows up in the process list.
security -i <<COMMANDS >/dev/null
create-keychain -p $password "$KEYCHAIN"
set-keychain-settings "$KEYCHAIN"
unlock-keychain -p $password "$KEYCHAIN"
import "$work/identity.p12" -k "$KEYCHAIN" -P $password -T /usr/bin/codesign
set-key-partition-list -S apple-tool:,apple:,codesign: -s -k $password "$KEYCHAIN"
add-generic-password -U -a wingsuit -s $SERVICE -l "Wingsuit code signing" -w $password
COMMANDS

security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null || fail "the identity wasn't created"
say "Created the signing identity \"$NAME\""
