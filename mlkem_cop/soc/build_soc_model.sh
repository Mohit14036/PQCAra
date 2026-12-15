#!/usr/bin/env bash
# Build the Verilator model of the ML-KEM SoC (mlkem_soc_top + mlkem_soc_tb.cpp),
# with SAIF tracing compiled in (used only when SAIF_FILE is set).
# Sources: synth/sys_files.txt (CVA6 + co-processor, the Vivado list) and soc/*.sv.
# Output: pqc_cva6/cva6/build/mlkem_cv64a6/elab/soc/Vmlkem_soc_top
# UART_DIV: UART bit time in cycles for this model (default 4, fast simulation).
# WAVE=1: FST waveform tracing instead of SAIF, model in elab/soc_wave.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)          # holds mlkem_cop/ and pqc_cva6/
CVA6=$ROOT/pqc_cva6/cva6
OUT=$CVA6/build/mlkem_cv64a6/elab/soc
TRACE=(--trace-saif); CFL="-O2"
if [[ "${WAVE:-0}" == 1 ]]; then OUT=${OUT}_wave; TRACE=(--trace-fst --trace-structs); CFL="-O2 -DWAVE_FST"; fi
source "$ROOT/pqc_cva6/config/setenv.sh"
mkdir -p "$OUT"
FILES=()
while read -r p; do FILES+=("$ROOT/$p"); done < "$HERE/../synth/sys_files.txt"
INCS=()
while read -r d; do INCS+=("+incdir+$CVA6/$d"); done < "$HERE/../synth/sys_inc.txt"
cd "$OUT"
verilator --build -j "${NUM_JOBS:-12}" --no-timing --cc --exe "${TRACE[@]}" -O3 \
  --top-module mlkem_soc_top -GUartDiv="${UART_DIV:-4}" \
  --unroll-count 256 -Wno-fatal -Wno-lint -Wno-style -Wno-UNOPTFLAT -Wno-MULTIDRIVEN \
  "$CVA6/verilator_config.vlt" "${INCS[@]}" \
  "$CVA6/vendor/pulp-platform/common_cells/include/common_cells/registers.svh" \
  "${FILES[@]}" "$HERE/mlkem_soc_bram.sv" "$HERE/mlkem_soc_uart.sv" "$HERE/mlkem_soc_top.sv" \
  "$HERE/mlkem_soc_tb.cpp" -CFLAGS "$CFL" --Mdir "$OUT" -o Vmlkem_soc_top > "$OUT/build.log" 2>&1 || true
if grep -q "^%Error" "$OUT/build.log" || [[ ! -x "$OUT/Vmlkem_soc_top" ]]; then
  grep -A4 "^%Error" "$OUT/build.log" | head -60; tail -5 "$OUT/build.log"; exit 1
fi
ls -la "$OUT/Vmlkem_soc_top"
