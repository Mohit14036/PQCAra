#!/usr/bin/env bash
# Builds and runs the standalone poly unit testbench (tb_poly.sv + tb_poly.cpp):
# NTT, INTT, BASEMUL, PADD and PSUB against the C reference on 200 random inputs.
# Takes seconds, against tens of minutes for the same check on the full SoC.
set -euo pipefail
cd "$(dirname "$0")"
# Verilator 5.050 from the CVA6 tool tree if present, else the one on PATH.
VERILATOR=${VERILATOR:-$(ls ../../../pqc_cva6/tools/verilator-v5.050/bin/verilator 2> /dev/null || command -v verilator)}
"$VERILATOR" --cc --exe --build -O2 -j 4 -Wall \
  -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY \
  -Mdir obj_poly --top-module tb_poly \
  ../src/mlkem_cop_pkg.sv ../src/mlkem_cop_polymem.sv ../src/mlkem_cop_mulmod.sv ../src/mlkem_cop_poly.sv \
  tb_poly.sv tb_poly.cpp
./obj_poly/Vtb_poly
