#!/usr/bin/env bash
# Build the real-lane ML-KEM-768 program under several vfu_pqc performance
# configurations, check each against the NIST KAT vectors, and print a
# cycle-count table.
#
# Usage: run_config_sweep.sh [config_file] [num_vectors]
#   config_file : lines of "<name>|<verilator defines>" (default: built-in set;
#                 an empty define list builds the defaults in pqc_config.vh)
# The first configuration is the reference for the speedup column.
#   num_vectors : NIST KAT vectors to check per configuration (default 100)
# Each configuration builds in /tmp/pqc_cfg/<name>; the per-instruction
# profile of vector 0 is kept in /tmp/pqc_cfg/<name>/profile.txt.
set -euo pipefail

PQC=$(cd "$(dirname "$0")" && pwd)
ARA=$(cd "$PQC/../../.." && pwd)
NIST=$ARA/kyber_kem_hardware/kyber_package/vectors/vecs_kemtop_nist
NVEC=${2:-100}
JOBS=${JOBS:-3}

CFG=${1:-}
if [ -z "$CFG" ]; then
  CFG=$(mktemp)
  cat > "$CFG" <<'CFGS'
baseline|+define+PQC_NTT_BF=1 +define+PQC_KECCAK_R=1 +define+PQC_BM_G=0 +define+PQC_STREAM=0 +define+PQC_PACK=0 +define+PQC_COMPRESS=0
stream|+define+PQC_NTT_BF=1 +define+PQC_KECCAK_R=1 +define+PQC_BM_G=0 +define+PQC_STREAM=1 +define+PQC_PACK=0 +define+PQC_COMPRESS=0
pack|+define+PQC_NTT_BF=1 +define+PQC_KECCAK_R=1 +define+PQC_BM_G=0 +define+PQC_STREAM=0 +define+PQC_PACK=1 +define+PQC_COMPRESS=0
ntt_bf16|+define+PQC_NTT_BF=16 +define+PQC_KECCAK_R=1 +define+PQC_BM_G=0 +define+PQC_STREAM=0 +define+PQC_PACK=0 +define+PQC_COMPRESS=0
basemul_g1|+define+PQC_NTT_BF=1 +define+PQC_KECCAK_R=1 +define+PQC_BM_G=1 +define+PQC_STREAM=0 +define+PQC_PACK=0 +define+PQC_COMPRESS=0
keccak_r4|+define+PQC_NTT_BF=1 +define+PQC_KECCAK_R=4 +define+PQC_BM_G=0 +define+PQC_STREAM=0 +define+PQC_PACK=0 +define+PQC_COMPRESS=0
default|
performance|+define+PQC_NTT_BF=16 +define+PQC_KECCAK_R=4 +define+PQC_BM_G=4 +define+PQC_STREAM=1 +define+PQC_PACK=1 +define+PQC_COMPRESS=1
CFGS
fi

run_one() {
  local name=${1%%|*} defs=${1#*|}
  local work=/tmp/pqc_cfg/$name
  mkdir -p "$work"
  WORK=$work PQC_DEFINES=$defs bash "$PQC/run_lane_sim.sh" tb_lane_kem_program \
    "+vec=$NIST/kat_vec_0.txt" +prof > "$work/profile.txt" 2>&1 || true
  local bin=$work/obj/tb_lane_kem_program pass=0
  if grep -q "RESULT:.*PASS" "$work/profile.txt"; then
    pass=$(seq 0 $((NVEC - 1)) | xargs -P4 -I{} sh -c \
      "\"$bin\" \"+vec=$NIST/kat_vec_{}.txt\" | grep -c 'RESULT:.*PASS'" | awk '{s+=$1} END{print s+0}')
  fi
  local kg en de
  kg=$(grep -oP 'keygen: PQC-unit busy cycles = \K[0-9]+' "$work/profile.txt" || echo -)
  en=$(grep -oP 'encaps: PQC-unit busy cycles = \K[0-9]+' "$work/profile.txt" || echo -)
  de=$(grep -oP 'decaps: PQC-unit busy cycles = \K[0-9]+' "$work/profile.txt" || echo -)
  echo "$name $kg $en $de $pass" > "$work/summary.txt"
}
export -f run_one
export PQC NIST NVEC

grep -v '^\s*$' "$CFG" | tr '\n' '\0' | xargs -0 -P"$JOBS" -I{} bash -c 'run_one "$@"' _ {}

printf '%-14s %8s %8s %8s %10s %8s %s\n' config KeyGen Encaps Decaps round-trip speedup "KAT pass"
base=""
grep -v '^\s*$' "$CFG" | while IFS='|' read -r name _; do
  read -r _ kg en de pass < "/tmp/pqc_cfg/$name/summary.txt"
  if [ "$kg" = "-" ]; then printf '%-14s build or vector-0 failure, see /tmp/pqc_cfg/%s/profile.txt\n' "$name" "$name"; continue; fi
  tot=$((kg + en + de))
  [ -z "$base" ] && base=$tot
  printf '%-14s %8d %8d %8d %10d %7.2fx %d/%d\n' "$name" "$kg" "$en" "$de" "$tot" \
    "$(echo "$base / $tot" | bc -l)" "$pass" "$NVEC"
done
