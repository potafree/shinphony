#!/usr/bin/env bash
set -euo pipefail

REPO="$(cd "$NATIVE_IOS_ROOT/.." && pwd)"
G3="$REPO/docs/iterations/iter-20261211-native-rewrite/g3"
CATALOG="$NATIVE_IOS_ROOT/Packages/ShinDesign/Tests/ShinDesignUIKitTests/G3/G3Catalog.swift"

fail() {
  echo "50-g3-mockups: $1" >&2
  exit 1
}

[ -f "$G3/index.md" ] || fail "missing g3/index.md"
[ -f "$G3/decision.md" ] || fail "missing g3/decision.md"
[ -f "$CATALOG" ] || fail "missing G3Catalog.swift"

count=0
while IFS= read -r name; do
  count=$((count + 1))
  grep -qF "$name" "$G3/index.md" || fail "index.md does not list $name"
done < <(grep -oE '"[a-z0-9-]+\.png"' "$CATALOG" | tr -d '"')

[ "$count" -eq 14 ] || fail "catalog lists $count PNGs, expected 14"

for id in UI-1 UI-2 UI-3 UI-4 UI-5 UI-6; do
  grep -q "$id" "$G3/decision.md" || fail "decision.md has no row for $id"
done

if grep -rnE '//|/\*' "$NATIVE_IOS_ROOT/Packages/ShinDesign/Tests/ShinDesignUIKitTests/G3/" --include='*.swift' | grep -v 'https://' >/dev/null; then
  fail "new comments in G3 Swift sources (M94)"
fi

if grep -qE '192\.0\.2\.(1[0-9]{2}|2[0-9]{2}|[3-9][0-9]{2})' "$CATALOG" "$NATIVE_IOS_ROOT/Packages/ShinDesign/Tests/ShinDesignUIKitTests/G3/G3ViewHelpers.swift"; then
  fail "example host outside the documented 192.0.2.x set"
fi

echo "50-g3-mockups: 14 images indexed, UI-1..UI-6 decided, no new comments"
