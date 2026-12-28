#!/bin/bash
# signing-identity.sh find, against a stand-in for security(1).
set -euo pipefail

script="$(cd "$(dirname "$0")/../.." && pwd)/tools/signing-identity.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

a=0123456789ABCDEF0123456789ABCDEF01234567
b=89ABCDEF0123456789ABCDEF0123456789ABCDEF
failures=0

expect() {
  local label="$1" want="$2" got
  printf '#!/bin/bash\ncat <<LIST\n%s\nLIST\n' "$3" >"$work/security"
  chmod +x "$work/security"
  got="$(NOTPROTON_SECURITY="$work/security" "$script" find 2>/dev/null)"
  if [ "$got" != "$want" ]; then
    echo "signcheck: $label: expected $want, got $got" >&2
    failures=$((failures + 1))
  fi
}

expect "no identity signs ad hoc" "-" "     0 identities found"
expect "an untrusted self-signed identity is used" "$a" \
  "  1) $a \"NotProton Local Signing\" (CSSMERR_TP_NOT_TRUSTED)
     1 identities found"
expect "another identity is not picked" "-" "  1) $b \"Apple Development: Someone (TEAMID)\""
expect "a longer name is not a match" "-" "  1) $b \"NotProton Local Signing 2\""
expect "the same identity listed twice is one" "$a" \
  "  1) $a \"NotProton Local Signing\"
  1) $a \"NotProton Local Signing\" (CSSMERR_TP_NOT_TRUSTED)"
expect "two of the same name are ambiguous" "-" \
  "  1) $a \"NotProton Local Signing\"
  2) $b \"NotProton Local Signing\""

[ "$failures" = 0 ] || exit 1
echo "==> signcheck: 6 cases pass"
