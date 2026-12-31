#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
result=0
for check in "$root"/checks.d/*.sh; do
    bash "$check" --self-test || result=1
    if [[ "${1:-}" != "--self-test" ]]; then
        bash "$check" || result=1
    fi
done
exit "$result"
