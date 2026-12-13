#!/usr/bin/env bash
# Synthesize the whole PQC functional unit (vfu_pqc and every primitive it
# instantiates) with Yosys for a Lattice ECP5, keeping the hierarchy so the
# report shows the area of each block as well as the total.
#
# Usage: synth_vfu_pqc.sh <out_dir> [defines...]
#   synth_vfu_pqc.sh /tmp/synth_default
#   synth_vfu_pqc.sh /tmp/synth_orig -DPQC_NTT_BF=1 -DPQC_BM_G=0 -DPQC_STREAM=0 \
#                    -DPQC_PACK=0 -DPQC_COMPRESS=0
# Requires Yosys with the slang SystemVerilog front-end (both ship in OSS CAD
# Suite); set $YOSYS if yosys is not on PATH. Expect hours, not minutes: the
# wide register files inside the serial blocks are slow to map.
#
# Outputs in <out_dir>: stat.txt (hierarchical cell counts, totals at the end),
# yosys.log, and netlist.json.
set -euo pipefail
OUT=${1:?usage: synth_vfu_pqc.sh <out_dir> [defines...]}; shift
PQC=$(cd "$(dirname "$0")" && pwd)
ARA=$(cd "$PQC/../../.." && pwd)
DEPS=$ARA/hardware/deps
YOSYS=${YOSYS:-yosys}
mkdir -p "$OUT"
"$YOSYS" -m slang -l "$OUT/yosys.log" -p "
  read_slang --keep-hierarchy -I $ARA/hardware/include -I $DEPS/common_cells/include $* \
    --top pqc_synth_top \
    $PQC/stub_riscv_axi_pkg.sv $PQC/stub_cva6_config_pkg.sv \
    $DEPS/fpnew/src/fpnew_pkg.sv $DEPS/common_cells/src/cf_math_pkg.sv \
    $ARA/hardware/include/rvv_pkg.sv $ARA/hardware/include/ara_pkg.sv \
    $ARA/hardware/src/pqc/*.v $ARA/hardware/src/lane/vfu_pqc.sv $PQC/pqc_synth_top.sv
  hierarchy -top pqc_synth_top
  synth_ecp5 -noflatten -top pqc_synth_top -json $OUT/netlist.json
  tee -o $OUT/stat.txt stat -top pqc_synth_top
" > /dev/null
echo "done: $OUT/stat.txt"
