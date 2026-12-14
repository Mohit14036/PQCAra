# Out-of-context synthesis and place & route of CVA6 with the ML-KEM
# co-processor (mlkem_sys_synth_top), configuration mlkem_cv64a6.
# Usage: vivado -mode batch -source sys_synth.tcl -tclargs <part> <period_ns> <outdir>
# Sources: tree/ (copied by stage_sys.sh). sys_files.txt lists them relative
# to tree/, packages first (Vivado compiles in list order); sys_inc.txt lists
# the include directories relative to tree/pqc_cva6/cva6.
lassign $argv part period out
set here [file normalize [file dirname [info script]]]
set cva6 $here/tree/pqc_cva6/cva6
file mkdir $out
set_param general.maxThreads 6
set_part $part

set f [open $here/sys_files.txt]; set files [split [string trim [read $f]] "\n"]; close $f
set f [open $here/sys_inc.txt];   set incs  [split [string trim [read $f]] "\n"]; close $f
set srcs {}
foreach p $files { lappend srcs $here/tree/$p }
set incdirs {}
foreach d $incs { lappend incdirs $cva6/$d }

# Register macros, included by every source file (as in CVA6's FPGA flow)
set regs $cva6/vendor/pulp-platform/common_cells/include/common_cells/registers.svh
read_verilog -sv $regs
set_property -dict {file_type {Verilog Header} is_global_include 1} [get_files $regs]
read_verilog -sv $srcs

set xdc $out/clock.xdc
set fh [open $xdc w]
puts $fh "create_clock -name clk -period $period \[get_ports clk_i\]"
puts $fh "set_false_path -from \[get_ports rst_ni\]"
close $fh
read_xdc $xdc

synth_design -top mlkem_sys_synth_top -part $part -mode out_of_context \
  -flatten_hierarchy rebuilt -include_dirs $incdirs
write_checkpoint -force $out/synth.dcp
report_utilization -file $out/synth_util.rpt
report_utilization -hierarchical -hierarchical_depth 4 -file $out/synth_util_hier.rpt
report_timing_summary -file $out/synth_timing.rpt
puts "RESULT synth WNS [get_property SLACK [get_timing_paths]] period $period"

opt_design
place_design
phys_opt_design
route_design
phys_opt_design
write_checkpoint -force $out/route.dcp
report_route_status -file $out/route_status.rpt
report_utilization -file $out/route_util.rpt
report_utilization -hierarchical -hierarchical_depth 4 -file $out/route_util_hier.rpt
report_timing_summary -file $out/route_timing.rpt
report_timing -max_paths 20 -nworst 1 -unique_pins -file $out/route_paths.rpt
report_power -file $out/route_power.rpt
set wns [get_property SLACK [get_timing_paths]]
set whs [get_property SLACK [get_timing_paths -hold]]
puts "RESULT route WNS $wns WHS $whs period $period Fmax [format %.1f [expr 1000.0 / ($period - $wns)]] MHz"
