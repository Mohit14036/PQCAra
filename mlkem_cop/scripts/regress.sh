#!/usr/bin/env bash
# Run the co-processor tests on CVA6 in parallel and print one line per test.
#
# Usage: scripts/regress.sh [--build] [test ...]
#   default tests: phase1_test ... phase7_test and phase6_kat (all 100 vectors)
#   --build rebuilds the Verilator model once before the runs.
# Logs: build/mlkem_cv64a6/simulation/direct/<test>/testharness.log (CVA6 tree)
# and regress_logs/<test>.log (override the directory with REGRESS_OUT).
# JOBS: number of simulations at the same time (default 3).
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=${REGRESS_OUT:-$ROOT/regress_logs}
mkdir -p "$OUT"
rm -f "$OUT"/*.log "$OUT"/*.status

BUILD=0
if [[ "${1:-}" == "--build" ]]; then BUILD=1; shift; fi
TESTS=("$@")
[[ ${#TESTS[@]} -eq 0 ]] && TESTS=(phase1_test phase2_test phase3_test phase4_test phase5_test phase7_test phase6_kat)

if [[ $BUILD == 1 ]]; then
  "$ROOT/scripts/run_test.sh" "${TESTS[0]}" --build-only || exit 1
fi

# At most JOBS simulations at once: each model needs about 2.5 GB.
JOBS=${JOBS:-3}
for t in "${TESTS[@]}"; do
  while (( $(jobs -rp | wc -l) >= JOBS )); do wait -n; done
  ( "$ROOT/scripts/run_test.sh" "$t" > "$OUT/$t.log" 2>&1; echo $? > "$OUT/$t.status" ) &
done
wait

# PASS needs exit status 0 of run_test.sh (harness success and the test's PASSED line).
fail=0
for t in "${TESTS[@]}"; do
  if [[ "$(cat "$OUT/$t.status" 2> /dev/null)" == 0 ]]; then r=PASS; else r=FAIL; fail=1; fi
  printf '%-14s %s  %s\n' "$t" "$r" "$(grep -a -m1 -o 'after [0-9]* cycles' "$OUT/$t.log")"
done
exit $fail
