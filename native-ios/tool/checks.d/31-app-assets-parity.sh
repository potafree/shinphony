#!/usr/bin/env bash
# NR-44: validate standalone native-ios/App assets, launch screen, entitlements, Info.plist, and privacy manifest.
set -euo pipefail
ROOT="${NATIVE_IOS_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
REPO="$(cd "$ROOT/.." && pwd)"
failed=0
check_png() {
  local p="$ROOT/App/$1"
  if python3 - "$p" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
if not p.is_file():
    sys.exit(1)
head = p.read_bytes()[:8]
sys.exit(0 if head == b"\x89PNG\r\n\x1a\n" and p.stat().st_size > 24 else 1)
PY
  then
    echo "  ok   $1"
  else
    echo "  FAIL $1 (missing or invalid PNG)" >&2
    failed=$((failed + 1))
  fi
}
check_json() {
  local p="$ROOT/App/$1"
  if python3 -c 'import json, sys; json.load(open(sys.argv[1], encoding="utf-8"))' "$p" 2>/dev/null; then
    echo "  ok   $1"
  else
    echo "  FAIL $1 (missing or invalid JSON)" >&2
    failed=$((failed + 1))
  fi
}
check_plist() {
  local p="$ROOT/App/$1"
  if python3 -c 'import plistlib, sys; plistlib.load(open(sys.argv[1], "rb"))' "$p" 2>/dev/null; then
    echo "  ok   $1"
  else
    echo "  FAIL $1 (missing or invalid plist)" >&2
    failed=$((failed + 1))
  fi
}
check_xml() {
  local p="$ROOT/App/$1"
  if python3 -c 'import xml.etree.ElementTree as ET, sys; ET.parse(sys.argv[1])' "$p" 2>/dev/null; then
    echo "  ok   $1"
  else
    echo "  FAIL $1 (missing or invalid XML)" >&2
    failed=$((failed + 1))
  fi
}
for f in AppIcon-1024.png AppIcon-1024-dark.png AppIcon-1024-tinted.png; do
  check_png "Assets.xcassets/AppIcon.appiconset/$f"
done
check_json "Assets.xcassets/AppIcon.appiconset/Contents.json"
for f in LaunchImage.png LaunchImage@2x.png LaunchImage@3x.png; do
  check_png "Assets.xcassets/LaunchImage.imageset/$f"
done
check_json "Assets.xcassets/LaunchImage.imageset/Contents.json"
check_xml "Base.lproj/LaunchScreen.storyboard"
check_plist "Info.plist"
check_plist "Shinphony.entitlements"
check_plist "PrivacyInfo.xcprivacy"
launch=$(/usr/libexec/PlistBuddy -c "Print :UILaunchStoryboardName" "$ROOT/App/Info.plist" 2>/dev/null || true)
[ "$launch" = "LaunchScreen" ] || { echo "  DIFF UILaunchStoryboardName='$launch'" >&2; failed=$((failed + 1)); }
python3 "$ROOT/tool/config_parity.py" --root "$REPO" --json | python3 -c '
import json, sys
owned = {"url_schemes", "NSLocalNetworkUsageDescription", "NSMicrophoneUsageDescription", "NSFaceIDUsageDescription",
         "NSSpeechRecognitionUsageDescription", "NSPhotoLibraryUsageDescription", "NSCameraUsageDescription",
         "NSBonjourServices", "UIApplicationSupportsIndirectInputEvents", "export_compliance", "privacy_required_reasons"}
rows = [r for r in json.load(sys.stdin)["rows"] if r["item"] in owned]
bad = [r["item"] for r in rows if r["status"] == "DIFF"]
print("  config items owned by NR-44: %d, DIFF %d %s" % (len(rows), len(bad), " ".join(bad)))
sys.exit(1 if bad or len(rows) != len(owned) else 0)
' || failed=$((failed + 1))
echo "app-assets-parity: $failed problem(s)"
[ "$failed" -eq 0 ]
