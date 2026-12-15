#!/usr/bin/env bash
# Switching activity of the ML-KEM SoC while it runs a program, for Vivado.
# Usage: soc/run_saif.sh <program.hex> <period_ps> <outdir>
# 1. runs the program once on the SoC model to get its WIN lines (power_bench
#    prints the cycle windows of KeyGen, Encaps, Decaps and the whole loop);
# 2. reruns it once per window with SAIF tracing: <outdir>/<window>.saif.gz.
# period_ps: clock period of the implementation the SAIF is for (40000 for
# 25 MHz); it only sets the SAIF time stamps.
set -euo pipefail
HEX=$(realpath "$1"); PERIOD=$2; OUT=$(mkdir -p "$3" && realpath "$3")
HERE=$(cd "$(dirname "$0")" && pwd)
SIM=$(realpath "$HERE/../../pqc_cva6/cva6/build/mlkem_cv64a6/elab/soc/Vmlkem_soc_top")
cd "$OUT"
"$SIM" +MEM_INIT="$HEX" > plain.log 2>&1
grep -aq "test: PASSED" plain.log || { cat plain.log; exit 1; }
grep -a "^WIN" plain.log > windows.txt
while read -r _ name a b; do
  ( SAIF_FILE=$OUT/$name.saif SAIF_START=$a SAIF_END=$((b - 1)) SAIF_PERIOD_PS=$PERIOD \
      "$SIM" +MEM_INIT="$HEX" > "$name.log" 2>&1
    grep -aq "test: PASSED" "$name.log" && gzip -f "$name.saif" ) &
done < windows.txt
wait
cat windows.txt; ls -la "$OUT"/*.saif.gz
