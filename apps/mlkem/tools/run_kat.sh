#!/usr/bin/env bash
# Run the ML-KEM program on the full Ara simulation for NIST KAT vectors.
# Usage: run_kat.sh <first> <last> [jobs]      (vectors kat_vec_<first>..<last>)
# Needs the Verilator build of the configuration (CFG, default pqc):
#   make -C hardware verilate config=$CFG buildpath=build_$CFG
# Each vector gets its own ELF (the vector is compiled in), simulated in parallel.
# Results: /tmp/mlkem_kat/<n>.log ; the summary is printed at the end.
set -euo pipefail
CFG=${CFG:-pqc}   # hardware/apps configuration (pqc or pqc_min)
FIRST=${1:?first vector}; LAST=${2:?last vector}; JOBS=${3:-4}
HERE=$(cd "$(dirname "$0")" && pwd); ARA=$(cd "$HERE/../../.." && pwd)
VECS=$ARA/kyber_kem_hardware/kyber_package/vectors/vecs_kemtop_nist
SIM=$ARA/hardware/build_$CFG/verilator/Vara_tb_verilator
OUT=${OUT:-/tmp/mlkem_kat}
mkdir -p "$OUT"
for n in $(seq "$FIRST" "$LAST"); do
  # vec.h sits next to main.c (one level above tools/), which is where the program includes it from
  python3 "$HERE/gen_vec.py" "$VECS/kat_vec_$n.txt" > "$HERE/../vec.h"
  (cd "$ARA/apps" && make bin/mlkem config=$CFG > /dev/null 2>&1)
  cp "$ARA/apps/bin/mlkem" "$OUT/mlkem_$n"
done
export SIM OUT
seq "$FIRST" "$LAST" | xargs -P "$JOBS" -I{} sh -c \
  '"$SIM" -l ram,"$OUT/mlkem_{}",elf > "$OUT/{}.log" 2>&1 || true'
# A vector counts only if its own log names that vector and reports PASS.
pass=0
for n in $(seq "$FIRST" "$LAST"); do
  if grep -q "^vector kat_vec_$n\$" "$OUT/$n.log" && grep -q 'RESULT: ML-KEM-768 on Ara PASS' "$OUT/$n.log"; then
    pass=$((pass + 1))
  fi
done
distinct=$(cd "$OUT" && md5sum mlkem_* | awk '{print $1}' | sort -u | wc -l)
echo "ML-KEM-768 on full Ara: $pass / $((LAST - FIRST + 1)) vectors PASS ($distinct distinct programs)"
# restore the default vector so a plain build uses vector 0
python3 "$HERE/gen_vec.py" "$VECS/kat_vec_0.txt" > "$HERE/../vec.h"
