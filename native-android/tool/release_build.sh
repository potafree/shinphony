#!/usr/bin/env bash
set -euo pipefail

ANDROID_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

REQUIRE_SIGNED=0
FCM_CONFIG_PROPERTY=""
GRADLE_ARGS=()
for arg in "$@"; do
    if [[ "$arg" == "--require-signed" ]]; then
        REQUIRE_SIGNED=1
    else
        if [[ "$arg" == -Pshinphony.firebaseConfig=* ]]; then
            FCM_CONFIG_PROPERTY="${arg#*=}"
        fi
        GRADLE_ARGS+=("$arg")
    fi
done

# Fail-closed all-or-none external release signing validation (never echo secret values).
KS_PATH="${SHINPHONY_ANDROID_KEYSTORE_PATH:-}"
KS_PASS="${SHINPHONY_ANDROID_KEYSTORE_PASSWORD:-}"
KEY_ALIAS="${SHINPHONY_ANDROID_KEY_ALIAS:-}"
KEY_PASS="${SHINPHONY_ANDROID_KEY_PASSWORD:-}"

SET_COUNT=0
MISSING_VARS=()
for var_name in \
    SHINPHONY_ANDROID_KEYSTORE_PATH \
    SHINPHONY_ANDROID_KEYSTORE_PASSWORD \
    SHINPHONY_ANDROID_KEY_ALIAS \
    SHINPHONY_ANDROID_KEY_PASSWORD; do
    if [[ -n "${!var_name:-}" ]]; then
        SET_COUNT=$((SET_COUNT + 1))
    else
        MISSING_VARS+=("$var_name")
    fi
done

SIGNED_MODE=0
if [[ "$SET_COUNT" -gt 0 || "$REQUIRE_SIGNED" -eq 1 ]]; then
    if [[ "${#MISSING_VARS[@]}" -gt 0 ]]; then
        echo "FAIL: External release signing requires all 4 environment variables; missing: ${MISSING_VARS[*]}" >&2
        exit 1
    fi
    if [[ "$KS_PATH" = /* ]]; then
        RESOLVED_KS="$KS_PATH"
    else
        RESOLVED_KS="$ANDROID_ROOT/$KS_PATH"
    fi
    if [[ ! -f "$RESOLVED_KS" ]]; then
        echo "FAIL: External release signing keystore file does not exist on disk (verify SHINPHONY_ANDROID_KEYSTORE_PATH)" >&2
        exit 1
    fi
    SIGNED_MODE=1
fi

if [[ "$SIGNED_MODE" -eq 1 ]]; then
    echo "============================================================"
    echo "SIGNING MODE: SIGNED"
    echo "============================================================"
else
    echo "============================================================"
    echo "SIGNING MODE: UNSIGNED (local verification only)"
    echo "============================================================"
fi

resolve_build_root() {
    python3 - "$ANDROID_ROOT" <<'PY'
import hashlib
import os
from pathlib import Path
import sys

root = Path(sys.argv[1]).resolve()
env_root = os.environ.get("SHINPHONY_ANDROID_BUILD_ROOT", "").strip()
if env_root:
    print(Path(env_root))
    sys.exit(0)

checkout_hash = hashlib.sha1(str(root).encode("utf-8")).hexdigest()[:8]
if len(root.parents) >= 3:
    ancestor_tmp = root.parents[2] / "tmp"
    if ancestor_tmp.is_dir():
        print(ancestor_tmp / f"shinphony-android-build-{checkout_hash}")
        sys.exit(0)

tmpdir = os.environ.get("TMPDIR", "").strip()
if tmpdir and Path(tmpdir).is_dir():
    print(Path(tmpdir) / f"shinphony-android-build-{checkout_hash}")
    sys.exit(0)

print(root / "build")
PY
}

resolve_apksigner() {
    if command -v apksigner >/dev/null 2>&1; then
        command -v apksigner
        return 0
    fi
    if [[ -n "${ANDROID_HOME:-}" && -d "$ANDROID_HOME/build-tools" ]]; then
        local latest
        latest="$(find "$ANDROID_HOME/build-tools" -maxdepth 2 -name apksigner -type f | sort -V | tail -n 1)"
        if [[ -n "$latest" ]]; then
            echo "$latest"
            return 0
        fi
    fi
    return 1
}

resolve_jarsigner() {
    if [[ -n "${JAVA_HOME:-}" && -x "$JAVA_HOME/bin/jarsigner" ]]; then
        echo "$JAVA_HOME/bin/jarsigner"
        return 0
    fi
    if command -v jarsigner >/dev/null 2>&1; then
        command -v jarsigner
        return 0
    fi
    return 1
}

sha256_file() {
    if command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1"
    else
        sha256sum "$1"
    fi
}

echo "==> [1/7] Running Android repository guardrails & 8-locale Play metadata validation"
bash "$ANDROID_ROOT/tool/check.sh"
if [[ -d "$ANDROID_ROOT/store/play/listings" ]]; then
    python3 "$ANDROID_ROOT/tool/check_play_metadata.py"
else
    echo "SKIP: $ANDROID_ROOT/store/play/listings not present (public OSS source tree); skipping Play Store metadata check"
fi

BUILD_ROOT="$(resolve_build_root)"
APK_DIR="$BUILD_ROOT/app/outputs/apk/release"
BUNDLE_DIR="$BUILD_ROOT/app/outputs/bundle/release"

echo "==> [2/7] Cleaning stale release artifacts before build"
rm -f "$APK_DIR"/app-release*.apk "$APK_DIR"/output-metadata.json "$BUNDLE_DIR"/app-release.aab

echo "==> [3/7] Building release AAB and APK (R8 full mode + Baseline Profile)"
(
    cd "$ANDROID_ROOT"
    if [[ "${#GRADLE_ARGS[@]}" -gt 0 ]]; then
        ./gradlew --no-daemon :app:bundleRelease :app:assembleRelease "${GRADLE_ARGS[@]}"
    else
        ./gradlew --no-daemon :app:bundleRelease :app:assembleRelease
    fi
)

METADATA_FILE="$APK_DIR/output-metadata.json"
if [[ ! -f "$METADATA_FILE" ]]; then
    echo "FAIL: Missing APK output metadata at $METADATA_FILE" >&2
    exit 1
fi

APK_BASENAME="$(python3 - "$METADATA_FILE" <<'PY'
import json
import sys

meta = json.loads(open(sys.argv[1], encoding="utf-8").read())
elements = meta.get("elements") or []
if len(elements) != 1 or not elements[0].get("outputFile"):
    print("FAIL: Unexpected output-metadata.json elements", file=sys.stderr)
    sys.exit(1)
print(elements[0]["outputFile"])
PY
)"

RELEASE_APK="$APK_DIR/$APK_BASENAME"
if [[ ! -f "$RELEASE_APK" ]]; then
    echo "FAIL: Built release APK listed in output-metadata.json not found: $RELEASE_APK" >&2
    exit 1
fi

if [[ "$SIGNED_MODE" -eq 1 && "$APK_BASENAME" != "app-release.apk" ]]; then
    echo "FAIL: Expected signed app-release.apk in SIGNED mode, got $APK_BASENAME" >&2
    exit 1
fi
if [[ "$SIGNED_MODE" -eq 0 && "$APK_BASENAME" != "app-release-unsigned.apk" ]]; then
    echo "FAIL: Expected app-release-unsigned.apk in UNSIGNED mode, got $APK_BASENAME" >&2
    exit 1
fi

RELEASE_AAB="$BUNDLE_DIR/app-release.aab"
if [[ ! -f "$RELEASE_AAB" ]]; then
    echo "FAIL: Could not find release AAB at $RELEASE_AAB" >&2
    exit 1
fi

if [[ "$SIGNED_MODE" -eq 1 ]]; then
    echo "==> [4/7] Verifying cryptographic signatures on signed APK and AAB"
    APKSIGNER="$(resolve_apksigner)" || { echo "FAIL: apksigner not found" >&2; exit 1; }
    JARSIGNER="$(resolve_jarsigner)" || { echo "FAIL: jarsigner not found" >&2; exit 1; }
    KEYTOOL="$(dirname "$JARSIGNER")/keytool"
    python3 "$ANDROID_ROOT/tool/verify_release_artifacts.py" "$RELEASE_APK" "$RELEASE_AAB" \
        --apksigner "$APKSIGNER" --jarsigner "$JARSIGNER" --keytool "$KEYTOOL"
else
    echo "==> [4/7] Skipping apksigner/jarsigner verify (UNSIGNED local verification mode)"
fi

echo "==> [5/7] Verifying 16 KB ELF alignment, DT_SONAME, and JNI export hygiene on APK and AAB"
bash "$ANDROID_ROOT/tool/checks.d/20-elf-16k.sh" --apk "$RELEASE_APK"
bash "$ANDROID_ROOT/tool/checks.d/20-elf-16k.sh" --aab "$RELEASE_AAB"

echo "==> [6/7] Scrubbing release APK and AAB for secrets and host paths + verifying Baseline Profile"
SCRUB_ARGS=(--apk "$RELEASE_APK" --aab "$RELEASE_AAB")
FCM_CONFIG_PATH="${SHINPHONY_FIREBASE_CONFIG:-$FCM_CONFIG_PROPERTY}"
if [[ -n "$FCM_CONFIG_PATH" ]]; then
    if [[ "$FCM_CONFIG_PATH" != /* ]]; then
        FCM_CONFIG_PATH="$ANDROID_ROOT/$FCM_CONFIG_PATH"
    fi
    SCRUB_ARGS+=(--allow-fcm-client-key-from "$FCM_CONFIG_PATH")
fi
bash "$ANDROID_ROOT/tool/checks.d/60-scrub-secrets.sh" "${SCRUB_ARGS[@]}"

if [[ "$SIGNED_MODE" -eq 0 ]]; then
    python3 "$ANDROID_ROOT/tool/verify_release_artifacts.py" "$RELEASE_APK" "$RELEASE_AAB"
fi

echo "==> [7/7] Release artifact checksums (SHA-256)"
sha256_file "$RELEASE_APK"
sha256_file "$RELEASE_AAB"
echo "Release build verified successfully."
