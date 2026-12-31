#!/usr/bin/env bash
# check.sh contract: drop-ins run in name order and a failing drop-in fails the run.
set -euo pipefail
ROOT="${NATIVE_IOS_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
FIX="$ROOT/tool/checks.d/fixtures"
OUT="$(mktemp -d "${TMPDIR:-/tmp}/check-sh-selftest.XXXXXX")"
trap 'rm -rf "${OUT:?}"' EXIT

run_check() {
  env TMPDIR="$OUT" CHECK_PACKAGES= SKIP_TOOL_TESTS=1 SKIP_XCODEBUILD=1 CHECKS_D="$1" SELFTEST_OUT="$OUT/order.txt" \
    bash "$ROOT/tool/check.sh" >"$OUT/log.txt" 2>&1
}

failed=0
if ! run_check "$FIX/order"; then
  echo "selftest: passing drop-ins made check.sh fail" >&2
  cat "$OUT/log.txt" >&2
  failed=1
fi
order="$( (cat "$OUT/order.txt" 2>/dev/null || true) | tr '\n' ' ')"
if [ "$order" != "10-first 20-second 30-third " ]; then
  echo "selftest: drop-in order was '$order', want '10-first 20-second 30-third '" >&2
  failed=1
fi
rm -f "$OUT/order.txt"
if run_check "$FIX/failing"; then
  echo "selftest: a failing drop-in did not fail check.sh" >&2
  failed=1
fi
order="$( (cat "$OUT/order.txt" 2>/dev/null || true) | tr '\n' ' ')"
if [ "$order" != "10-fails 20-still-runs " ]; then
  echo "selftest: after a failing drop-in the order was '$order', want '10-fails 20-still-runs '" >&2
  failed=1
fi
[ "$failed" -eq 0 ] && echo "selftest: order + failure propagation ok"

stub_root="$OUT/perf-fake-root"
mkdir -p "$stub_root/Packages/FakeBudgets" "$stub_root/tool" "$OUT/stub-bin"
printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$stub_root/tool/host_ui_test.sh"
chmod +x "$stub_root/tool/host_ui_test.sh"
printf '%s\n' '#!/usr/bin/env bash' 'filter=""; prev=""' 'for a in "$@"; do if [ "$prev" = "--filter" ]; then filter="$a"; fi; prev="$a"; done' 'method="${filter##*/}"' 'if [ "${PERF_STUB_MODE:-passed}" = "skipped" ]; then' '  echo "Test Case '\''-[Suite $method]'\'' skipped (0.001 seconds)."' 'else' '  echo "Test Case '\''-[Suite $method]'\'' passed (0.001 seconds)."' '  echo "PERF_BUDGET stub=1"' 'fi' 'exit 0' >"$OUT/stub-bin/swift"
chmod +x "$OUT/stub-bin/swift"
printf '%s\n' 'swift fake-budget FakeBudgets debug FakeTests/testFake 1' >"$OUT/perf_budgets.txt"

run_perf_stub() {
  env PATH="$OUT/stub-bin:$PATH" TMPDIR="$OUT" NATIVE_IOS_ROOT="$stub_root" PERF_BUDGET_TABLE="$OUT/perf_budgets.txt" PERF_BUDGET_ATTEMPTS=1 PERF_STUB_MODE="$1" bash "$ROOT/tool/checks.d/60-perf-budgets.sh" >"$OUT/perf-$1.log" 2>&1
}

if ! run_perf_stub passed; then
  echo "selftest: a passing perf budget from PERF_BUDGET_TABLE did not pass" >&2
  cat "$OUT/perf-passed.log" >&2
  failed=1
fi
if run_perf_stub skipped; then
  echo "selftest: a skipped perf budget passed the runner" >&2
  cat "$OUT/perf-skipped.log" >&2
  failed=1
fi
d_dir="$OUT/perf-d/checks.d"
mkdir -p "$d_dir/perf_budgets.d"
cp "$ROOT/tool/checks.d/60-perf-budgets.sh" "$d_dir/"
printf '%s\n' 'swift main-budget FakeBudgets debug FakeTests/testMain 1' >"$d_dir/perf_budgets.txt"
printf '%s\n' '# task file' 'swift task-budget FakeBudgets debug FakeTests/testTask 1' >"$d_dir/perf_budgets.d/NR-00.txt"
if ! env PATH="$OUT/stub-bin:$PATH" TMPDIR="$OUT" NATIVE_IOS_ROOT="$stub_root" PERF_BUDGET_ATTEMPTS=1 PERF_STUB_MODE=passed bash "$d_dir/60-perf-budgets.sh" >"$OUT/perf-d.log" 2>&1 \
    || ! grep -q "all 2 budgets passed" "$OUT/perf-d.log"; then
  echo "selftest: perf_budgets.d rows were not run after the main table" >&2
  cat "$OUT/perf-d.log" >&2
  failed=1
fi
[ "$failed" -eq 0 ] && echo "selftest: perf-budget table + perf_budgets.d + skipped-fails ok"
exit "$failed"
