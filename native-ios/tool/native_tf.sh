#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export TMPDIR="${TMPDIR:-/tmp}"
[ -d "$TMPDIR" ] || TMPDIR="$(mktemp -d)"
if [ -z "${DEVELOPER_DIR:-}" ] && [ -n "${SHINPHONY_PINNED_XCODE:-}" ] && [ -d "$SHINPHONY_PINNED_XCODE" ]; then
  export DEVELOPER_DIR="$SHINPHONY_PINNED_XCODE"
fi
TIMEOUT="${TIMEOUT:-1800}"
FORMAL_BUNDLE_ID="net.potafree.shinphony"
BUNDLE_ID="${NATIVE_TF_BUNDLE_ID:-$FORMAL_BUNDLE_ID}"
TEAM_ID="DKSW9646HG"
SIGNING_IDENTITY="Apple Distribution"
FORMAL_CONFIG="${NATIVE_TF_FORMAL_CONFIG:-$ROOT/Config/Formal.xcconfig}"
FORMAL_BUILD_FLOOR=222
# NR-66: the app embeds two extensions (Extensions/targets.yml). Their ids come from the project's identifier set
# (Extensions/Config/Active.xcconfig), never from a command-line PRODUCT_BUNDLE_IDENTIFIER, which would give every
# target the app's id. Archive signs automatically; export signs manually with one App Store profile per bundle
# (the ASC key may not use cloud signing).
EXTENSIONS_CONFIG="$ROOT/Extensions/Config/Active.xcconfig"
EXTENSION_SUFFIXES="NotificationService TaskActivity"
RECORD_FILE="${NATIVE_TF_BUILD_NUMBER_FILE:-$ROOT/Config/build-number.txt}"
DERIVED="$TMPDIR/shinphony-native-tf-derived"
ARCHIVE_OUT="$TMPDIR/shinphony-native-tf-archive"
APP_PATH="$ARCHIVE_OUT/Shinphony.xcarchive"
IPA_DEFAULT="$ARCHIVE_OUT/Shinphony.ipa"
PLIST="$TMPDIR/shinphony-native-tf-ExportOptions.plist"
SYSTEM_PATH="/usr/bin:/bin:/usr/sbin:/sbin"

usage() {
  cat <<'EOF'
usage: native_tf.sh [--print-command] [--build-number N] [archive|validate|upload|all]
Formal TestFlight pipeline for net.potafree.shinphony and its two extensions (archive: automatic signing; export: one App Store profile per bundle).
Default mode is all. --print-command only prints commands (no build, no keychain).
Build number: --build-number, else NATIVE_TF_BUILD_NUMBER/SPIKE_BUILD_NUMBER, else last recorded + 1; must exceed 222; archive/all must also exceed the recorded build.
Never passes SHINPHONY_PRO_UNLOCKED_FOR_INTERNAL_TESTING in formal builds.
Auth env for real validate/upload: ASC_API_KEY_ID+ASC_API_ISSUER_ID+ASC_API_KEY_PATH, or APPLE_ID+APP_SPECIFIC_PASSWORD.
EOF
}

PRINT_COMMAND=0
MODE=""
ARG_BUILD_NUMBER=""
while [ $# -gt 0 ]; do
  case "$1" in
    --print-command|--dry-run) PRINT_COMMAND=1; shift ;;
    --build-number) [ $# -ge 2 ] || { echo "native_tf: --build-number needs a value" >&2; exit 64; }; ARG_BUILD_NUMBER="$2"; shift 2 ;;
    --build-number=*) ARG_BUILD_NUMBER="${1#--build-number=}"; shift ;;
    -h|--help) usage; exit 0 ;;
    archive|validate|upload|all) MODE="$1"; shift ;;
    *) echo "native_tf: unknown argument: $1" >&2; usage >&2; exit 64 ;;
  esac
done
[ -n "$MODE" ] || MODE="all"

if [ "$BUNDLE_ID" != "$FORMAL_BUNDLE_ID" ]; then
  echo "native_tf: refusing non-formal bundle id: $BUNDLE_ID" >&2
  exit 64
fi
project_bundle_id() {
  local active="$EXTENSIONS_CONFIG" included
  included="$(sed -n 's/^#include "\(.*\)"$/\1/p' "$active" 2>/dev/null | head -1)"
  [ -n "$included" ] && active="$(dirname "$EXTENSIONS_CONFIG")/$included"
  sed -n 's/^SHIN_APP_BUNDLE_ID *= *\([A-Za-z0-9.-]*\).*$/\1/p' "$active" 2>/dev/null | head -1
}
PROJECT_BUNDLE_ID="$(project_bundle_id)"
if [ "$PROJECT_BUNDLE_ID" != "$BUNDLE_ID" ]; then
  echo "native_tf: the project builds ${PROJECT_BUNDLE_ID:-<unknown>}, not $BUNDLE_ID (Extensions/Config/Active.xcconfig)" >&2
  exit 64
fi
if grep -q "SHINPHONY_PRO_UNLOCKED_FOR_INTERNAL_TESTING" "$FORMAL_CONFIG" 2>/dev/null; then
  echo "native_tf: refusing formal build: $FORMAL_CONFIG contains SHINPHONY_PRO_UNLOCKED_FOR_INTERNAL_TESTING" >&2
  exit 1
fi

recorded_build_number() {
  local value="0"
  if [ -f "$RECORD_FILE" ]; then
    value="$(tr -d ' \t\r\n' <"$RECORD_FILE")"
  fi
  case "$value" in
    ''|*[!0-9]*) value=0 ;;
  esac
  printf '%s' "$value"
}

RECORDED="$(recorded_build_number)"
if [ -n "$ARG_BUILD_NUMBER" ]; then
  BUILD_NUMBER="$ARG_BUILD_NUMBER"
elif [ -n "${NATIVE_TF_BUILD_NUMBER:-}" ]; then
  BUILD_NUMBER="$NATIVE_TF_BUILD_NUMBER"
elif [ -n "${SPIKE_BUILD_NUMBER:-}" ]; then
  BUILD_NUMBER="$SPIKE_BUILD_NUMBER"
elif [ -n "${BUILD_NUMBER:-}" ]; then
  BUILD_NUMBER="$BUILD_NUMBER"
else
  BUILD_NUMBER=$((RECORDED + 1))
fi
case "$BUILD_NUMBER" in
  ''|*[!0-9]*|0*)
    echo "native_tf: invalid build number: $BUILD_NUMBER" >&2
    exit 64
    ;;
esac
if [ "$BUILD_NUMBER" -le "$FORMAL_BUILD_FLOOR" ]; then
  echo "native_tf: build number $BUILD_NUMBER must exceed formal floor $FORMAL_BUILD_FLOOR" >&2
  exit 64
fi
if { [ "$MODE" = "archive" ] || [ "$MODE" = "all" ]; } && [ "$BUILD_NUMBER" -le "$RECORDED" ]; then
  echo "native_tf: build number $BUILD_NUMBER must exceed recorded $RECORDED" >&2
  exit 64
fi

run_heavy() {
  if [ "$PRINT_COMMAND" = 1 ]; then
    printf '%s\n' "$*"
    return 0
  fi
  if [ "$TIMEOUT" != "0" ] && command -v timeout >/dev/null 2>&1; then
    timeout "$TIMEOUT" nice -n 10 "$@"
  elif [ "$TIMEOUT" != "0" ] && command -v gtimeout >/dev/null 2>&1; then
    gtimeout "$TIMEOUT" nice -n 10 "$@"
  else
    nice -n 10 "$@"
  fi
}

run_export() {
  if [ "$PRINT_COMMAND" = 1 ]; then
    printf 'PATH=%s %s\n' "$SYSTEM_PATH" "$*"
    return 0
  fi
  if [ "$TIMEOUT" != "0" ] && command -v timeout >/dev/null 2>&1; then
    timeout "$TIMEOUT" nice -n 10 env "PATH=$SYSTEM_PATH" "$@"
  elif [ "$TIMEOUT" != "0" ] && command -v gtimeout >/dev/null 2>&1; then
    gtimeout "$TIMEOUT" nice -n 10 env "PATH=$SYSTEM_PATH" "$@"
  else
    env "PATH=$SYSTEM_PATH" "$@"
  fi
}

ipa_path() {
  if [ -n "${NATIVE_TF_IPA:-}" ]; then
    printf '%s' "$NATIVE_TF_IPA"
  elif [ -n "${SPIKE_IPA:-}" ]; then
    printf '%s' "$SPIKE_IPA"
  else
    printf '%s' "$IPA_DEFAULT"
  fi
}

# The ASC key for xcodebuild's automatic signing (archive and export). Print mode shows placeholders only.
xcode_auth() {
  XCODE_AUTH=()
  if [ "$PRINT_COMMAND" = 1 ]; then
    XCODE_AUTH=(-authenticationKeyPath "<ASC_API_KEY_PATH>" -authenticationKeyID "<ASC_API_KEY_ID>" -authenticationKeyIssuerID "<ASC_API_ISSUER_ID>")
  elif [ -n "${ASC_API_KEY_ID:-}" ] && [ -n "${ASC_API_ISSUER_ID:-}" ] && [ -n "${ASC_API_KEY_PATH:-}" ]; then
    XCODE_AUTH=(-authenticationKeyPath "$ASC_API_KEY_PATH" -authenticationKeyID "$ASC_API_KEY_ID" -authenticationKeyIssuerID "$ASC_API_ISSUER_ID")
  fi
}

# One line per signed bundle: the app and each embedded extension.
print_signing() {
  local suffix
  printf 'signing: %s manual app-store-connect team %s\n' "$BUNDLE_ID" "$TEAM_ID"
  for suffix in $EXTENSION_SUFFIXES; do
    printf 'signing: %s.%s manual app-store-connect team %s\n' "$BUNDLE_ID" "$suffix" "$TEAM_ID"
  done
}

auth_args() {
  if [ "$PRINT_COMMAND" = 1 ]; then
    printf '%s' "--apiKey <ASC_API_KEY_ID> --apiIssuer <ASC_API_ISSUER_ID>"
    return 0
  fi
  if [ -n "${ASC_API_KEY_ID:-}" ] && [ -n "${ASC_API_ISSUER_ID:-}" ] && [ -n "${ASC_API_KEY_PATH:-}" ]; then
    printf '%s %s %s %s %s %s' "--apiKey" "$ASC_API_KEY_ID" "--apiIssuer" "$ASC_API_ISSUER_ID" "--apiKeyPath" "$ASC_API_KEY_PATH"
    return 0
  fi
  if [ -n "${APPLE_ID:-}" ] && [ -n "${APP_SPECIFIC_PASSWORD:-}" ]; then
    printf '%s %s %s %s' "--username" "$APPLE_ID" "--password" "$APP_SPECIFIC_PASSWORD"
    return 0
  fi
  echo "native_tf: set ASC_API_KEY_ID/ASC_API_ISSUER_ID/ASC_API_KEY_PATH or APPLE_ID/APP_SPECIFIC_PASSWORD" >&2
  return 1
}

require_ipa() {
  if [ "$PRINT_COMMAND" = 1 ]; then
    return 0
  fi
  [ -f "$(ipa_path)" ] || { echo "native_tf: IPA not found: $(ipa_path) (run archive first)" >&2; exit 1; }
}

export_options() {
  cat >"$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>destination</key>
	<string>export</string>
	<key>method</key>
	<string>app-store-connect</string>
	<key>teamID</key>
	<string>DKSW9646HG</string>
	<key>signingStyle</key>
	<string>manual</string>
	<key>signingCertificate</key>
	<string>Apple Distribution</string>
	<key>provisioningProfiles</key>
	<dict>
		<key>${BUNDLE_ID}</key>
		<string>Shinphony App Store APNs 20261015</string>
		<key>${BUNDLE_ID}.NotificationService</key>
		<string>Shinphony Notification Service App Store</string>
		<key>${BUNDLE_ID}.TaskActivity</key>
		<string>Shinphony Task Activity App Store</string>
	</dict>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
	<key>uploadSymbols</key>
	<false/>
	<key>stripSwiftSymbols</key>
	<true/>
</dict>
</plist>
PLIST
  printf '%s' "$PLIST"
}

do_archive() {
  local options
  options="$(export_options)"
  mkdir -p "$ARCHIVE_OUT"
  # Archive signs automatically: a manual profile given on the command line
  # also reaches the SwiftPM resource bundle targets, which reject it. The
  # Export re-signs manually: the ASC key may not use cloud-managed
  # distribution signing ("Cloud signing permission error", TF 7), so each
  # bundle has its own formal App Store profile (tool/tf_pipeline/files/ios/tf222-signing/ExportOptions.plist).
  # Formal builds never unlock Pro for internal testing.
  xcode_auth
  print_signing
  run_heavy xcodebuild archive \
    -project "$ROOT/Shinphony.xcodeproj" \
    -scheme Shinphony \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$APP_PATH" \
    -derivedDataPath "$DERIVED" \
    -allowProvisioningUpdates \
    ${XCODE_AUTH[@]+"${XCODE_AUTH[@]}"} \
    "CODE_SIGN_STYLE=Automatic" \
    "DEVELOPMENT_TEAM=$TEAM_ID" \
    "CURRENT_PROJECT_VERSION=$BUILD_NUMBER"
  if [ "$PRINT_COMMAND" = 0 ]; then
    # A stale IPA from an earlier run must never be validated or uploaded.
    find "$ARCHIVE_OUT" -maxdepth 1 -name '*.ipa' -delete
  fi
  run_export xcodebuild -exportArchive \
    -archivePath "$APP_PATH" \
    -exportPath "$ARCHIVE_OUT" \
    -exportOptionsPlist "$options" \
    -allowProvisioningUpdates \
    ${XCODE_AUTH[@]+"${XCODE_AUTH[@]}"}
  if [ "$PRINT_COMMAND" = 0 ]; then
    local found_ipa
    found_ipa="$(find "$ARCHIVE_OUT" -maxdepth 1 -name '*.ipa' -print | head -1)"
    [ -n "$found_ipa" ] || { echo "native_tf: exported IPA missing in $ARCHIVE_OUT" >&2; exit 1; }
    # The export names the IPA after the display name; validate/upload read IPA_DEFAULT.
    [ "$found_ipa" = "$IPA_DEFAULT" ] || mv "$found_ipa" "$IPA_DEFAULT"
    printf '%s\n' "$BUILD_NUMBER" >"$RECORD_FILE"
  fi
}

do_validate() {
  require_ipa
  local auth
  auth="$(auth_args)"
  run_heavy xcrun altool --validate-app --type ios --file "$(ipa_path)" $auth
}

do_upload() {
  require_ipa
  local auth
  auth="$(auth_args)"
  run_heavy xcrun altool --upload-app --type ios --file "$(ipa_path)" $auth
}

case "$MODE" in
  archive) do_archive ;;
  validate) do_validate ;;
  upload) do_upload ;;
  all) do_archive; do_validate; do_upload ;;
esac
