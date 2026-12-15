#!/usr/bin/env bash
# Stage the ML-KEM SoC for Vivado on another machine: the CVA6 + co-processor
# tree (synth/stage_sys.sh), the SoC sources and scripts, and program images.
# Usage: soc/stage_soc.sh <dir> <program.hex>...
# Then, on that machine:
#   cd <dir> && ./go_soc.sh <part> <period_ns> <name> <program.hex> [flow]
#   cd <dir> && ./go_power.sh <name> <saif>...     (power of results/<name>)
set -euo pipefail
OUT=${1:?usage: stage_soc.sh <dir> <program.hex>...}; shift
HERE=$(cd "$(dirname "$0")" && pwd)
"$HERE/../synth/stage_sys.sh" "$OUT" > /dev/null
mkdir -p "$OUT/tree/soc" "$OUT/hex"
cp "$HERE"/mlkem_soc_{bram,uart,top}.sv "$OUT/tree/soc/"
cp "$HERE"/soc_synth.tcl "$HERE"/soc_power.tcl "$OUT/"
for h in "$@"; do cp "$h" "$OUT/hex/"; done
cat > "$OUT/go_soc.sh" <<'GO'
#!/usr/bin/env bash
# One SoC implementation run; detach with setsid nohup ... > /dev/null 2>&1 &
cd "$(dirname "$0")"
source "${VIVADO_SETTINGS:-/tools/Xilinx/Vivado/2022.2/settings64.sh}"
mkdir -p results
vivado -mode batch -nojournal -log "results/$3.log" -source soc_synth.tcl \
  -tclargs "$1" "$2" "results/$3" "$4" "${5:-default}" > /dev/null 2>&1
echo $? > "results/$3.exit"
GO
cat > "$OUT/go_power.sh" <<'GO'
#!/usr/bin/env bash
# Power of results/<name>/route.dcp for each SAIF (uncompressed) given.
cd "$(dirname "$0")"
source "${VIVADO_SETTINGS:-/tools/Xilinx/Vivado/2022.2/settings64.sh}"
n=$1; shift
mkdir -p "results/$n/power"
vivado -mode batch -nojournal -log "results/$n/power.log" -source soc_power.tcl \
  -tclargs "results/$n/route.dcp" "results/$n/power/p" "$@" > /dev/null 2>&1
echo $? > "results/$n/power.exit"
GO
chmod +x "$OUT/go_soc.sh" "$OUT/go_power.sh"
echo "staged in $OUT"
