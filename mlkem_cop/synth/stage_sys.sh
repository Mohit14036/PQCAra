#!/usr/bin/env bash
# Collect everything sys_synth.tcl needs (CVA6 + co-processor sources, include
# directories) into one directory, ready to copy to the machine with Vivado.
# Usage: synth/stage_sys.sh <dir>
# Then, on that machine: cd <dir> && ./go_sys.sh <part> <period_ns> <name>
# e.g.  ./go_sys.sh xc7a200tsbg484-1 40.0 a200t_25   (Nexys Video, 25 MHz)
set -euo pipefail
OUT=${1:?usage: stage_sys.sh <dir>}
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)          # holds mlkem_cop/ and pqc_cva6/
CVA6=pqc_cva6/cva6
mkdir -p "$OUT/tree"
cp "$HERE"/{sys_synth.tcl,sys_files.txt,sys_inc.txt} "$OUT/"
# Source files, packages first (Vivado compiles in list order).
while read -r p; do
  mkdir -p "$OUT/tree/$(dirname "$p")"
  cp "$ROOT/$p" "$OUT/tree/$p"
done < "$HERE/sys_files.txt"
# Include directories, copied whole.
while read -r d; do
  mkdir -p "$OUT/tree/$CVA6/$d"
  cp -r "$ROOT/$CVA6/$d/." "$OUT/tree/$CVA6/$d/"
done < "$HERE/sys_inc.txt"
cat > "$OUT/go_sys.sh" <<'GO'
#!/usr/bin/env bash
# One whole-system Vivado run; keeps going if the session closes when started
# with: setsid nohup ./go_sys.sh <part> <period_ns> <name> > /dev/null 2>&1 &
cd "$(dirname "$0")"
source "${VIVADO_SETTINGS:-/tools/Xilinx/Vivado/2022.2/settings64.sh}"
mkdir -p results
vivado -mode batch -nojournal -log "results/$3.log" -source sys_synth.tcl \
  -tclargs "$1" "$2" "results/$3" > /dev/null 2>&1
echo $? > "results/$3.exit"
GO
chmod +x "$OUT/go_sys.sh"
echo "staged in $OUT"
