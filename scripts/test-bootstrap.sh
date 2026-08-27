#!/usr/bin/env bash
# Tests the parts of bootstrap.sh that are hard to exercise on any one machine —
# chiefly the multi-team case, which only appears if you belong to more than one
# Apple Developer team.
#
#   scripts/test-bootstrap.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GREEN=$'\033[32m'; RED=$'\033[31m'; RESET=$'\033[0m'

pass=0; fail=0
check() {
  local label="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    printf "  %s✓%s %s\n" "$GREEN" "$RESET" "$label"; pass=$((pass+1))
  else
    printf "  %s✗%s %s\n     expected: %s\n     actual:   %s\n" \
      "$RED" "$RESET" "$label" "$expected" "$actual"; fail=$((fail+1))
  fi
}

# Pull the real function out of bootstrap.sh so this tests the shipped code.
eval "$(sed -n '/^parse_identities()/,/^}/p' "$REPO_ROOT/scripts/bootstrap.sh")"

echo "parse_identities"

ONE='  1) 635E08BA "Apple Development: Someone (ABC123)"
     1 valid identities found'
check "single Apple Development identity" \
  "Apple Development: Someone (ABC123)" \
  "$(printf '%s' "$ONE" | parse_identities)"

TWO='  1) AAAA "Apple Development: Personal (P111)"
  2) BBBB "Apple Development: Work (W222)"
     2 valid identities found'
check "two identities both returned" \
  "Apple Development: Personal (P111)
Apple Development: Work (W222)" \
  "$(printf '%s' "$TWO" | parse_identities)"

LEGACY='  1) CCCC "iPhone Developer: Old Style (O333)"'
check "legacy iPhone Developer name" \
  "iPhone Developer: Old Style (O333)" \
  "$(printf '%s' "$LEGACY" | parse_identities)"

MIXED='  1) DDDD "Apple Development: Wanted (W444)"
  2) EEEE "Developer ID Application: Not Wanted (N555)"
  3) FFFF "Apple Distribution: Also Not Wanted (A666)"'
check "ignores Developer ID and Distribution certs" \
  "Apple Development: Wanted (W444)" \
  "$(printf '%s' "$MIXED" | parse_identities)"

check "no identities yields nothing" "" "$(printf '     0 valid identities found' | parse_identities)"

echo
echo "team ID validation"
for bad in "TOOSHORT" "waytoolongforateam" "lower12345" ""; do
  if [[ "$bad" =~ ^[A-Z0-9]{10}$ ]]; then
    printf "  %s✗%s rejected bad team ID %s\n" "$RED" "$RESET" "\"$bad\""; fail=$((fail+1))
  else
    printf "  %s✓%s rejects %s\n" "$GREEN" "$RESET" "\"$bad\""; pass=$((pass+1))
  fi
done
# Fabricated, not anyone's real team — a fixture has no reason to carry a real ID.
for good in "A1B2C3D4E5" "ABCDE12345"; do
  if [[ "$good" =~ ^[A-Z0-9]{10}$ ]]; then
    printf "  %s✓%s accepts %s\n" "$GREEN" "$RESET" "$good"; pass=$((pass+1))
  else
    printf "  %s✗%s wrongly rejected %s\n" "$RED" "$RESET" "$good"; fail=$((fail+1))
  fi
done

echo
printf "%d passed, %d failed\n" "$pass" "$fail"
[[ "$fail" -eq 0 ]]
