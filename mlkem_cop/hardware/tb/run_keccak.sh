#!/usr/bin/env bash
# Builds and runs the standalone Keccak unit testbench (tb_keccak.sv + tb_keccak.cpp):
# SHA3/SHAKE, GENA and NOISE against mlkem.c, with and without AXI back-pressure.
set -euo pipefail
cd "$(dirname "$0")"
# Verilator 5.050 from the CVA6 tool tree if present, else the one on PATH.
VERILATOR=${VERILATOR:-$(ls ../../../pqc_cva6/tools/verilator-v5.050/bin/verilator 2> /dev/null || command -v verilator)}
AXI=../../../pqc_cva6/cva6/vendor/pulp-platform/axi
MLKEM_C=../../../mlkem_c
mkdir -p obj_keccak
cc -O2 -c -I"$MLKEM_C" -o obj_keccak/ref_mlkem.o ref_mlkem.c
"$VERILATOR" --cc --exe --build -O2 -j 4 -Wall \
  -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Wno-fatal \
  -I"$AXI/include" -Mdir obj_keccak --top-module tb_keccak \
  -LDFLAGS "$PWD/obj_keccak/ref_mlkem.o" \
  "$AXI/src/axi_pkg.sv" ../src/mlkem_cop_pkg.sv ../src/mlkem_cop_dma.sv \
  ../src/mlkem_cop_keccak_core.sv ../src/mlkem_cop_keccak.sv \
  tb_axi_mem.sv tb_keccak.sv tb_keccak.cpp 2>&1 |
  { grep -A3 -E '%(Warning|Error).*(mlkem_cop_|tb_)|%Error' || true; }
./obj_keccak/Vtb_keccak
