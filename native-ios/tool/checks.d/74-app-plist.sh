#!/usr/bin/env bash
# NR-98: the app declares Local Network use (NR-29): usage text, the probe's Bonjour type and the denied-explanation
# string in the String Catalog. Checks the sources; with SHINPHONY_APP set, the built bundle too.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PLIST="$ROOT/App/Info.plist"
CATALOG="$ROOT/App/Localizable.xcstrings"
KEY=shinphony.localNetwork.deniedSettingsExplanation
failed=0
check_plist() {
  local plist="$1" where="$2"
  local usage
  usage="$(/usr/libexec/PlistBuddy -c 'Print :NSLocalNetworkUsageDescription' "$plist" 2>/dev/null || true)"
  [ -n "$usage" ] || { echo "  $where: no NSLocalNetworkUsageDescription"; failed=1; }
  /usr/libexec/PlistBuddy -c 'Print :NSBonjourServices' "$plist" 2>/dev/null | grep -qx '[[:space:]]*_shinphony\._tcp' \
    || { echo "  $where: NSBonjourServices lacks _shinphony._tcp"; failed=1; }
}
check_plist "$PLIST" "App/Info.plist"
python3 - "$CATALOG" "$KEY" <<'PY' || failed=1
import json, sys
path, key = sys.argv[1], sys.argv[2]
try:
    value = json.load(open(path))["strings"][key]["localizations"]["en"]["stringUnit"]["value"]
except Exception as error:
    print("  String Catalog: no %s (%s)" % (key, error)); sys.exit(1)
if "Local Network" not in value:
    print("  String Catalog: %s does not name Local Network" % key); sys.exit(1)
PY
if [ -n "${SHINPHONY_APP:-}" ]; then
  check_plist "$SHINPHONY_APP/Info.plist" "built app"
  plutil -p "$SHINPHONY_APP/en.lproj/Localizable.strings" 2>/dev/null | grep -q "\"$KEY\"" \
    || { echo "  built app: $KEY not compiled"; failed=1; }
fi
[ "$failed" -eq 0 ] && echo "74-app-plist: local-network keys present"
exit "$failed"
