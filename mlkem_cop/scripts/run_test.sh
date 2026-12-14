#!/usr/bin/env bash
# Build (optional), compile and run one co-processor test on CVA6 in Verilator.
#
# Usage: scripts/run_test.sh <test>          e.g. phase1_test
#        scripts/run_test.sh <test> --build  also rebuild the Verilator model first
#        scripts/run_test.sh <test> --build-only  rebuild the model, do not run
#
# Exit status 0 only if the test printed its own "PASSED" line and the harness
# reported success. The harness line alone is not enough: it is also printed
# for a run that was ended by a signal.
#
# The test source is sw/apps/<test>.c. Output (UART text and the pass/fail line)
# is printed from build/mlkem_cv64a6/simulation/direct/<test>/testharness.log.
# Environment: MAX_CYCLES (default 200M), SIM_TIMEOUT in seconds (default 7200),
#              DEFINES (compiler -D options, e.g. DEFINES="KAT_RUN=5"),
#              SIM_BIN (absolute path of a model copy to run instead of the built one),
#              RUN_TAG (suffix for the run directory).
set -euo pipefail

TEST=${1:?usage: run_test.sh <test> [--build]}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CVA6=$ROOT/../pqc_cva6/cva6
TARGET=mlkem_cv64a6
APPS=$ROOT/sw/apps

cd "$CVA6"
source ../config/setenv.sh

if [[ "${2:-}" == "--build" || "${2:-}" == "--build-only" ]]; then
  ./cook.py verilator-testharness-comp -t $TARGET -j "${NUM_JOBS:-8}" > "build_$TARGET.log" 2>&1
  # cook.py exits 0 even when Verilator fails, so look for errors explicitly.
  if grep -q "%Error" "build_$TARGET.log"; then grep -A3 "%Error" "build_$TARGET.log"; exit 1; fi
fi
if [[ "${2:-}" == "--build-only" ]]; then exit 0; fi

C=verif/tests/custom
# Tests that use the mlkem.h API are linked with the co-processor driver.
LIB_SRCS=()
if grep -q '#include "mlkem.h"' "$APPS/$TEST.c"; then LIB_SRCS=("$ROOT/sw/lib/mlkem_hw.c"); fi
# DEFINES="KAT_RUN=5 ..." passes -D options to the compiler.
DEF_OPTS=()
for d in ${DEFINES:-}; do DEF_OPTS+=(--options "D$d"); done
# One software compile at a time (cook.py is not meant to run concurrently).
exec 9> "build/$TARGET/sw_compile.lock"
flock 9
rm -f "build/$TARGET/compile/$TEST/$TEST.elf"
./cook.py sw-compile -t $TARGET -c ara-gcc --linker config/target/$TARGET/link.ld --out "$TEST" \
  --inc $C/env --inc $C/common --inc "$APPS" --inc "$ROOT/sw/lib" --inc "$ROOT/../mlkem_c" \
  --options O2 --options g --options static --options mcmodel=medany \
  --options fvisibility=hidden --options nostartfiles "${DEF_OPTS[@]}" \
  $C/common/syscalls.c $C/common/crt.S "${LIB_SRCS[@]}" "$APPS/$TEST.c" > /dev/null 2>&1 || true  # errors: compile.log below
if [[ ! -f build/$TARGET/compile/$TEST/$TEST.elf ]]; then
  cat build/$TARGET/compile/$TEST/compile.log; exit 1
fi
exec 9>&-

# Run the Verilator model directly (same arguments as cook.py's
# verilator-testharness-run) so the cycle limit can be raised: the harness
# stops at +time_out cycles, 2 million by default, which full ML-KEM runs exceed.
MAX_CYCLES=${MAX_CYCLES:-200000000}
# SIM_BIN: run a copy of the model instead (e.g. a snapshot kept while the
# model is rebuilt for the next change).
SIM=$(realpath -m "${SIM_BIN:-build/$TARGET/elab/sim_rtl_verilator_testharness/Variane_testharness}")
ELF=$PWD/build/$TARGET/compile/$TEST/$TEST.elf
# Address of the tohost symbol, from the ELF.
TOHOST=$(riscv64-unknown-elf-nm "$ELF" | awk '$3=="tohost"{print $1}')
# RUN_TAG: suffix of the run directory, so runs of one test on different
# models can go on at the same time.
RUNDIR=build/$TARGET/simulation/direct/$TEST${RUN_TAG:+_$RUN_TAG}
mkdir -p "$RUNDIR"
# The harness always writes instruction traces (over 1 GB for long runs).
# Unless TRACE=1, send them to /dev/null.
for f in trace_rvfi_hart_00.dasm trace_hart_0.dasm iti.traces encaps.traces; do
  rm -f "$RUNDIR/$f"
  [[ "${TRACE:-0}" == 1 ]] || ln -s /dev/null "$RUNDIR/$f"
done
LOG=$RUNDIR/testharness.log
(cd "$RUNDIR" && timeout "${SIM_TIMEOUT:-7200}" "$SIM" --seed 1 +debug_disable=1 "$ELF" \
   +time_out=$MAX_CYCLES +tb_performance_mode +UVM_VERBOSITY=UVM_NONE +elf_file="$ELF" \
   +core_name=cv64a6 +signature=signature_output +UVM_TESTNAME=uvmt_cva6_firmware_test_c \
   +report_file=testharness.log.yaml +tohost_addr=$TOHOST) > "$LOG" 2>&1 || true
grep -v -e "^\s*$" -e "Remote Bitbang" -e "Listening on port" -e "UVM_INFO" "$LOG"
grep -q "\*\*\* SUCCESS \*\*\*" "$LOG" && grep -aq "test: PASSED" "$LOG"
