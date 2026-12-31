#!/usr/bin/env bash
set -euo pipefail
ROOT="${NATIVE_IOS_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
REPO="$(cd "$ROOT/.." && pwd)"
exec nice -n 10 python3 "$ROOT/tool/config_parity.py" --root "$REPO" --strict "$@"
