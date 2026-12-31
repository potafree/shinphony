#!/usr/bin/env bash
set -euo pipefail
ROOT="${NATIVE_IOS_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
REPO="$(cd "$ROOT/.." && pwd)"
exec nice -n 10 bash "$REPO/tool/test_native_tf.sh"
