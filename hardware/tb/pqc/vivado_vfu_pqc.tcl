# Vivado synthesis, place-and-route and timing for the PQC functional unit.
#
# Usage (batch mode, from the folder that holds hardware/):
#   vivado -mode batch -source hardware/tb/pqc/vivado_vfu_pqc.tcl \
#          -tclargs <out_dir> <part> <clock_ns> [DEFINE=VAL ...]
# Example, original configuration:
#   ... -tclargs out_original xcvu13p-flga2577-2-e 5 PQC_NTT_BF=1 PQC_BM_G=0 \
#       PQC_STREAM=0 PQC_PACK=0 PQC_COMPRESS=0
#
# The unit is built out of context (no I/O pins), since inside Ara it sits
# in a lane, not at chip pins. Outputs in <out_dir>: utilization reports
# (total and per block), timing summary, and the Fmax line in fmax.txt.

set out     [lindex $argv 0]
set part    [lindex $argv 1]
set period  [lindex $argv 2]
set defines [lrange $argv 3 end]
file mkdir $out
set root [pwd]

read_verilog -sv [list \
  $root/hardware/tb/pqc/stub_riscv_axi_pkg.sv \
  $root/hardware/tb/pqc/stub_cva6_config_pkg.sv \
  $root/hardware/deps/fpnew/src/fpnew_pkg.sv \
  $root/hardware/deps/common_cells/src/cf_math_pkg.sv \
  $root/hardware/include/rvv_pkg.sv \
  $root/hardware/include/ara_pkg.sv]
# The primitives use SystemVerilog constructs (typedef enum), so all are read as SV.
read_verilog -sv [glob $root/hardware/src/pqc/*.v]
read_verilog -sv [list $root/hardware/src/lane/vfu_pqc.sv $root/hardware/tb/pqc/pqc_synth_top.sv]

# Clock constraint on the single clock input.
set xdc $out/clock.xdc
set f [open $xdc w]
puts $f "create_clock -name clk -period $period \[get_ports clk_i\]"
close $f
read_xdc -mode out_of_context $xdc

synth_design -top pqc_synth_top -part $part -mode out_of_context \
  -include_dirs $root/hardware/include -verilog_define $defines \
  -flatten_hierarchy rebuilt
report_utilization               -file $out/util_synth.txt
report_utilization -hierarchical -hierarchical_depth 3 -file $out/util_synth_hier.txt
if {[info exists ::env(PQC_KEEP_DCP)]} { write_checkpoint -force $out/synth.dcp }
opt_design
place_design
phys_opt_design
route_design
report_utilization               -file $out/util_routed.txt
report_utilization -hierarchical -hierarchical_depth 3 -file $out/util_routed_hier.txt
report_timing_summary -max_paths 10 -file $out/timing.txt
report_timing -max_paths 1 -nworst 1 -file $out/critical_path.txt

# Fmax from the worst setup slack: Fmax = 1 / (period - WNS).
set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set fmax [expr {1000.0 / ($period - $wns)}]
set f [open $out/fmax.txt w]
puts $f [format "period %.3f ns  WNS %.3f ns  Fmax %.1f MHz" $period $wns $fmax]
close $f
if {[info exists ::env(PQC_KEEP_DCP)]} { write_checkpoint -force $out/routed.dcp }