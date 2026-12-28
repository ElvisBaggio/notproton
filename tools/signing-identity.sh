#!/bin/bash
# The code signing identity for local app builds.
#
#   signing-identity.sh find      print the identity's SHA-1, or "-" (ad hoc) when there is none
#   signing-identity.sh create    create it once, in the login keychain
#
# macOS ties the App Management permission to the app's designated requirement. Ad hoc, that is
# the hash of one build, so every rebuild loses the permission. With a certificate it names the
# certificate and the bundle id, which a rebuild keeps. The certificate is self-signed: it is for
# this Mac only, and does not notarize or distribute anything.
set -euo pipefail

name="${NOTPROTON_SIGN_NAME:-NotProton Local Signing}"
security="${NOTPROTON_SECURITY:-/usr/bin/security}"

# Without -v: a self-signed certificate is not trusted by policy, and codesign does not need it to be.
# Two certificates of the same name are ambiguous, so neither is picked.
find_identity() {
  local list hashes
  list="$("$security" find-identity -p codesigning 2>/dev/null)" || list=""
  hashes="$(printf '%s\n' "$list" \
    | awk -v want="\"$name\"" 'index($0, want) && $2 ~ /^[0-9A-F]+$/ && length($2) == 40 { print $2 }' \
    | sort -u)"
  case "$hashes" in
    "") echo "-" ;;
    *$'\n'*) echo "signing-identity: more than one \"$name\" in the keychain, signing ad hoc" >&2; echo "-" ;;
    *) echo "$hashes" ;;
  esac
}

create_identity() {
  local existing work password
  existing="$(find_identity)"
  if [ "$existing" != "-" ]; then
    echo "signing-identity: \"$name\" already exists ($existing)"
    return
  fi
  if "$security" find-certificate -c "$name" >/dev/null 2>&1; then
    echo "signing-identity: a certificate named \"$name\" exists but cannot be used; check Keychain Access" >&2
    exit 1
  fi

  umask 077
  work="$(mktemp -d)"
  # shellcheck disable=SC2064  # expand now: the variable is local
  trap "rm -rf '$work'" EXIT
  cat >"$work/req.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $name
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
  password="$(/usr/bin/openssl rand -hex 16)"
  /usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 3650 \
    -config "$work/req.cnf" -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
  # The system's LibreSSL writes a PKCS#12 that security can read; OpenSSL 3 needs -legacy.
  /usr/bin/openssl pkcs12 -export -name "$name" -inkey "$work/key.pem" -in "$work/cert.pem" \
    -out "$work/identity.p12" -passout "pass:$password"
  # -x: the private key cannot be exported again. -T: only codesign is pre-authorized to ask for it.
  "$security" import "$work/identity.p12" -f pkcs12 -P "$password" -x -T /usr/bin/codesign >/dev/null

  existing="$(find_identity)"
  [ "$existing" != "-" ] || { echo "signing-identity: the identity was imported but is not usable" >&2; exit 1; }
  echo "signing-identity: created \"$name\" ($existing)"
}

case "${1:-}" in
  find) find_identity ;;
  create) create_identity ;;
  *) echo "usage: $0 find|create" >&2; exit 2 ;;
esac
