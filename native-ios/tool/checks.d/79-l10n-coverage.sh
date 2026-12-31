#!/usr/bin/env bash
# #906 PR 2: String Catalog coverage. Every catalog key has en / zh-Hans / zh-Hant with matching format specifiers,
# every ShinL10n key used in Swift exists, and the migrated UI packages have no unlocalized UIKit text literals
# (tool/l10n_coverage.py; allowlist in tool/l10n_allowlist.txt).
set -euo pipefail
ROOT="${NATIVE_IOS_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
exec nice -n 10 python3 "$ROOT/tool/l10n_coverage.py" --root "$ROOT" "$@"
