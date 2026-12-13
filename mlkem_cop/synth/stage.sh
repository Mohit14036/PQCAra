#!/usr/bin/env bash
# Collect everything synth.tcl needs into one directory, ready to copy to the
# machine that has Vivado.  Usage: synth/stage.sh <dir>
set -euo pipefail
OUT=${1:?usage: stage.sh <dir>}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CVA6=$ROOT/../pqc_cva6/cva6
mkdir -p "$OUT/src" "$OUT/cva6"
cp "$ROOT"/hardware/src/*.sv "$OUT/src/"
cp "$ROOT"/synth/{synth.tcl,mlkem_cop_synth_top.sv} "$OUT/"
cp "$CVA6"/core/include/{config_pkg.sv,build_config_pkg.sv,cvxif_types.svh} \
   "$CVA6"/config/target/mlkem_cv64a6/rtl_cfg_pkg.sv \
   "$CVA6"/corev_apu/tb/ariane_axi_pkg.sv \
   "$CVA6"/vendor/pulp-platform/common_cells/src/cf_math_pkg.sv \
   "$CVA6"/vendor/pulp-platform/obi/src/obi_pkg.sv \
   "$CVA6"/vendor/pulp-platform/axi/src/axi_pkg.sv "$OUT/cva6/"
