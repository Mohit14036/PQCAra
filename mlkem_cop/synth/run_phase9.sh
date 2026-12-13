#!/usr/bin/env bash
# Runs every Phase 9 Vivado job on the lab server and packs the reports into
# phase9_results.tgz. Start it from the unpacked folder:
#   nohup bash run_phase9.sh > run.log 2>&1 &
# It keeps running if the remote session closes. About 1-2 hours.
# Jobs (all out of context, placed and routed):
#   cop_u250_250  co-processor alone, U250, 4.0 ns
#   cop_u250_300  co-processor alone, U250, 3.333 ns
#   cop_k325t     co-processor alone, Kintex-7 325T (Genesys 2), 8.0 ns
#   sys_u250      CVA6 + co-processor, U250, 8.0 ns
#   sys_k325t     CVA6 + co-processor, Kintex-7 325T, 20.0 ns
set -u
cd "$(dirname "$0")"
source "${VIVADO_SETTINGS:-/tools/Xilinx/Vivado/2022.2/settings64.sh}"
mkdir -p results
date > results/start.txt

run() {
  local name=$1; shift
  ( vivado -mode batch -nojournal -log "results/$name.log" -source "$@" > /dev/null 2>&1
    echo $? > "results/$name.exit" ) &
}
run cop_u250_250 cop/synth.tcl     -tclargs xcu250-figd2104-2-e 4.0   results/cop_u250_250
run cop_u250_300 cop/synth.tcl     -tclargs xcu250-figd2104-2-e 3.333 results/cop_u250_300
run cop_k325t    cop/synth.tcl     -tclargs xc7k325tffg900-2    8.0   results/cop_k325t
run sys_u250     sys/sys_synth.tcl -tclargs xcu250-figd2104-2-e 8.0   results/sys_u250
run sys_k325t    sys/sys_synth.tcl -tclargs xc7k325tffg900-2    20.0  results/sys_k325t
wait
date > results/end.txt

{ for j in cop_u250_250 cop_u250_300 cop_k325t sys_u250 sys_k325t; do
    echo "== $j (vivado exit $(cat results/$j.exit))"
    grep -E "^ERROR|^RESULT" "results/$j.log" | head -5
  done; } | tee results/summary.txt
# Checkpoints are large and stay here; everything else goes into the archive.
tar czf phase9_results.tgz --exclude='*.dcp' results
echo "Done. Copy phase9_results.tgz back to the laptop."
