#!/usr/bin/env bash
# Build a Verilator model of the CVA6 + co-processor test harness that writes
# SAIF switching activity (see ariane_tb_saif.cpp). Same sources and options as
# cook.py's verilator-testharness-comp, plus --trace-saif, and this driver in
# place of corev_apu/tb/ariane_tb.cpp.
# Output: pqc_cva6/cva6/build/mlkem_cv64a6/elab/sim_saif/Variane_testharness
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
CVA6=$(cd "$HERE/../../pqc_cva6/cva6" && pwd)
TARGET=mlkem_cv64a6
OUT=$CVA6/build/$TARGET/elab/sim_saif
cd "$CVA6"
source ../config/setenv.sh
export CVA6_REPO_DIR=$CVA6 TARGET_CFG=$TARGET HPDCACHE_DIR=$CVA6/core/cache_subsystem/hpdcache
SPIKE=$CVA6/tools/spike
mkdir -p "$OUT"
verilator --build -j "${NUM_JOBS:-12}" --no-timing "$CVA6/verilator_config.vlt" \
  -f "$CVA6/config/target/$TARGET/Flist.cva6" -f "$CVA6/verif/tb/core/Flist.testharness" \
  -DPRELOAD=1 --unroll-count 256 -Wall -Werror-PINMISSING -Werror-IMPLICIT -Wno-fatal \
  -Werror-USERFATAL -Wno-PINCONNECTEMPTY -Wno-ASSIGNDLY -Wno-DECLFILENAME -Wno-UNUSED \
  -Wno-UNOPTFLAT -Wno-BLKANDNBLK -Wno-style \
  -LDFLAGS "-L$SPIKE/lib -Wl,-rpath,$SPIKE/lib -lfesvr -lriscv -ldisasm -lyaml-cpp -lpthread" \
  -CFLAGS "-I$CVA6 -I$SPIKE/include -I$SPIKE/include/riscv -I$SPIKE/include/disasm -I$CVA6/corev_apu/tb/dpi -std=c++17 -O3 -DVL_DEBUG" \
  --cc --vpi --trace-saif \
  --top-module ariane_testharness --threads-dpi none --Mdir "$OUT" -O3 \
  --exe "$HERE/ariane_tb_saif.cpp" "$CVA6/corev_apu/tb/dpi/SimDTM.cc" "$CVA6/corev_apu/tb/dpi/SimJTAG.cc" \
  "$CVA6/corev_apu/tb/dpi/remote_bitbang.cc" "$CVA6/corev_apu/tb/dpi/msim_helper.cc" > "$OUT/build.log" 2>&1
if grep -q "^%Error" "$OUT/build.log"; then grep -A3 "^%Error" "$OUT/build.log" | head -40; exit 1; fi
ls -la "$OUT/Variane_testharness"
