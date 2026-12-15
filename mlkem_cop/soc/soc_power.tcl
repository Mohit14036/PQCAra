# Power of a routed ML-KEM SoC from switching activity recorded while ML-KEM
# runs (SAIF from the SoC Verilator model, soc/run_saif.sh; gunzip first).
#
# Usage: vivado -mode batch -source soc_power.tcl -tclargs <route.dcp> <out_prefix> <saif>...
# One report per SAIF file: <out_prefix>_<saif name>.rpt and _hier.rpt, and a
# line "RESULT power <name> total <W> dynamic <W> static <W>"; the nets of the
# SAIF that match no netlist net are listed in <out_prefix>_<saif name>_match.txt.
# The SAIF period must be the clock period the checkpoint was built for.
lassign $argv dcp prefix
set saifs [lrange $argv 2 end]
open_checkpoint $dcp
foreach s $saifs {
  set name [file rootname [file tail $s]]
  reset_switching_activity -all
  # Remapped SAIF (power/saif_remap.py): the hierarchy is mlkem_soc_top/<cells>.
  set strip mlkem_soc_top
  if {[info exists ::env(SAIF_STRIP)]} { set strip $::env(SAIF_STRIP) }
  read_saif -strip_path $strip -out_file ${prefix}_${name}_match.txt $s
  report_power -file ${prefix}_${name}.rpt
  report_power -hierarchical_depth 4 -file ${prefix}_${name}_hier.rpt
  set fh [open ${prefix}_${name}.rpt]; set txt [read $fh]; close $fh
  regexp {Dynamic \(W\)\s*\|\s*([0-9.]+)} $txt -> dyn
  regexp {Device Static \(W\)\s*\|\s*([0-9.]+)} $txt -> sta
  regexp {Total On-Chip Power \(W\)\s*\|\s*([0-9.]+)} $txt -> tot
  set matched NA
  regexp {Design Nets Matched\s*\|\s*([^|]+?)\s*\|} $txt -> matched
  puts "RESULT power $name total $tot dynamic $dyn static $sta matched $matched"
}
