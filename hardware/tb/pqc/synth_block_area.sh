#!/usr/bin/env bash
# Synthesize one Kyber primitive block for a Lattice ECP5 with Yosys and
# report its area and the depth of its longest register-to-register path.
#
# Usage: synth_block_area.sh <top_module> [defines...]
#   e.g. synth_block_area.sh ntt_fwd -DPQC_NTT_BF=8
#        synth_block_area.sh keccak_f1600 -DPQC_KECCAK_R=4
#        synth_block_area.sh polyvec_tobytes -DPQC_PACK=1
# Requires Yosys (e.g. from OSS CAD Suite); set $YOSYS if it is not on PATH.
# <top_module> must live in hardware/src/pqc/<top_module>.v.
#
# Depth is the number of mapped cells (LUT4, carry, mux, DSP) on the longest
# path between flip-flops. It is a first-order proxy for the critical path,
# comparable between configurations of the same block, not a timing result.
set -euo pipefail
TOP=${1:?usage: synth_block_area.sh <top_module> [defines...]}; shift
PQC=$(cd "$(dirname "$0")" && pwd)
ARA=$(cd "$PQC/../../.." && pwd)
SRC=$ARA/hardware/src/pqc
YOSYS=${YOSYS:-yosys}
OUT=$(mktemp -d)
# Blocks split over several files (e.g. ntt_inv.v + ntt_inv_dyn.v) keep the helper in <top>_*.v
EXTRA=$(ls "$SRC/${TOP}"_*.v 2>/dev/null | tr '\n' ' ')
"$YOSYS" -q -p "read_verilog -sv -I$ARA/hardware/include $* \
  $SRC/montgomery_reduce.v $SRC/barrett_fixed.v $EXTRA $SRC/$TOP.v; \
  synth_ecp5 -top $TOP; tee -q -o $OUT/stat stat; \
  select -set comb t:TRELLIS_FF %n; tee -q -o $OUT/ltp ltp -noff @comb" > "$OUT/log" 2>&1 \
  || { tail -20 "$OUT/log"; exit 1; }
num() { grep -oP "\\d+(?=\\s+$1\$)" "$OUT/stat" || echo 0; }
# LUT-eq counts a carry cell (CCU2C) as two LUTs
printf '%s %s: LUT4=%s CCU2C=%s LUT-eq=%s FF=%s MULT18X18D=%s depth=%s\n' "$TOP" "$*" \
  "$(num LUT4)" "$(num CCU2C)" "$(( $(num LUT4) + 2 * $(num CCU2C) ))" "$(num TRELLIS_FF)" "$(num MULT18X18D)" "$(grep -oP 'length=\K\d+' "$OUT/ltp")"
rm -rf "$OUT"
