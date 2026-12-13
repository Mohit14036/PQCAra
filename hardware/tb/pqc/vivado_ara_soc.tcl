# Vivado synthesis, place-and-route and timing of the whole Ara SoC
# (CVA6 + Ara vector unit with the PQC unit in every lane + AXI + L2).
#
# Usage (batch mode, from the repo root, after generating the file list):
#   hardware/bender script vivado <targets> <defines> > ara_files.tcl
#   vivado -mode batch -source hardware/tb/pqc/vivado_ara_soc.tcl \
#          -tclargs <files.tcl> <out_dir> <part> <clock_ns> <NrLanes> <VLEN> <L2NumWords> [DEFINE=VAL ...]
#
# Built out of context (no I/O pins). L2NumWords is reduced from the
# simulation default (16 MB) to an FPGA-sized memory. Outputs in <out_dir>:
# utilization (total and per block), timing summary and fmax.txt.

lassign $argv files out part period lanes vlen l2words
set defines [lrange $argv 7 end]
file mkdir $out
create_project -in_memory -part $part

# The Bender file list uses $ROOT for the repo root.
set ROOT [pwd]
source $files
# The PQC primitives use SystemVerilog constructs (typedef enum).
set_property file_type SystemVerilog [get_files *.v]

set f [open $out/clock.xdc w]
puts $f "create_clock -name clk -period $period \[get_ports clk_i\]"
close $f
read_xdc -mode out_of_context $out/clock.xdc

# Extra defines (e.g. PQC_STANDALONE_OPS=0) join the ones from the Bender list.
set_property verilog_define [concat [get_property verilog_define [current_fileset]] $defines] [current_fileset]

synth_design -top ara_soc -part $part -mode out_of_context \
  -generic NrLanes=$lanes -generic VLEN=$vlen -generic L2NumWords=$l2words \
  -flatten_hierarchy rebuilt
report_utilization               -file $out/util_synth.txt
report_utilization -hierarchical -hierarchical_depth 6 -file $out/util_synth_hier.txt
if {[info exists ::env(PQC_KEEP_DCP)]} { write_checkpoint -force $out/synth.dcp }
opt_design
place_design
phys_opt_design
route_design
report_utilization               -file $out/util_routed.txt
report_utilization -hierarchical -hierarchical_depth 6 -file $out/util_routed_hier.txt
report_timing_summary -max_paths 10 -file $out/timing.txt
report_timing -max_paths 1 -nworst 1 -file $out/critical_path.txt

# Fmax from the worst setup slack: Fmax = 1 / (period - WNS).
set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set f [open $out/fmax.txt w]
puts $f [format "period %.3f ns  WNS %.3f ns  Fmax %.1f MHz" $period $wns [expr {1000.0 / ($period - $wns)}]]
close $f
if {[info exists ::env(PQC_KEEP_DCP)]} { write_checkpoint -force $out/routed.dcp }