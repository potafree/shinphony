#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
check="$(basename "$0" .sh)"
if [[ "${1:-}" == "--self-test" ]]; then
    exec python3 "$root/test_guardrails.py" "$check"
fi
exec python3 "$root/guardrails.py" "$check" "$@"
