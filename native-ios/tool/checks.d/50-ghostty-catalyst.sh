#!/usr/bin/env bash
# NR-105: GhosttyVT's Mac Catalyst slice is test-only.
# Checks the vendored XCFramework (slice platforms, sha256 pins), the retag
# unit tests, and that no Mac Catalyst Mach-O reaches the app: the app built
# by check.sh (SHINPHONY_APP) or a signed archive (SHINPHONY_ARCHIVE).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../../.." && pwd)"
export TMPDIR="${TMPDIR:-/tmp}"

python3 "$REPO/tool/build_libghostty_vt.py" --verify
python3 -m unittest discover -s "$REPO/native-ios/tool/checks.d" -p 'ghostty_catalyst_test.py'

bundles=()
[ -z "${SHINPHONY_APP:-}" ] || bundles+=("$SHINPHONY_APP")
[ -z "${SHINPHONY_ARCHIVE:-}" ] || bundles+=("$SHINPHONY_ARCHIVE/Products")
if [ ${#bundles[@]} -eq 0 ]; then
  echo "ghostty-catalyst: app scan skipped (no SHINPHONY_APP or SHINPHONY_ARCHIVE)"
  exit 0
fi
found=0
scanned=0
while IFS= read -r -d '' file; do
  case "$(file -b "$file")" in *Mach-O*) ;; *) continue ;; esac
  scanned=$((scanned + 1))
  if xcrun vtool -show-build "$file" 2>/dev/null | grep -q 'platform MACCATALYST'; then
    echo "ghostty-catalyst: Mac Catalyst Mach-O in the app: $file" >&2
    found=1
  fi
done < <(find "${bundles[@]}" -type f -print0)
echo "ghostty-catalyst: $scanned Mach-O file(s) scanned, Mac Catalyst found: $found"
exit "$found"
