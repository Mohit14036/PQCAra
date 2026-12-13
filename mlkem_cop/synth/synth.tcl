# Out-of-context synthesis and place & route of the co-processor alone.
# Usage: vivado -mode batch -source synth.tcl -tclargs <part> <period_ns> <outdir> [synth_only]
lassign $argv part period out synth_only
set here [file normalize [file dirname [info script]]]
file mkdir $out
set_param general.maxThreads 8
set_part $part

# Order matters: packages first.
read_verilog -sv [list \
  $here/cva6/cf_math_pkg.sv $here/cva6/obi_pkg.sv $here/cva6/config_pkg.sv $here/cva6/rtl_cfg_pkg.sv $here/cva6/build_config_pkg.sv \
  $here/cva6/axi_pkg.sv $here/cva6/ariane_axi_pkg.sv \
  $here/src/mlkem_cop_pkg.sv $here/src/mlkem_cop_polymem.sv $here/src/mlkem_cop_lsu.sv \
  $here/src/mlkem_cop_dma.sv $here/src/mlkem_cop_keccak_core.sv $here/src/mlkem_cop_keccak.sv \
  $here/src/mlkem_cop_mulmod.sv $here/src/mlkem_cop_poly.sv $here/src/mlkem_cop.sv $here/mlkem_cop_synth_top.sv]

set xdc $out/clock.xdc
set f [open $xdc w]
puts $f "create_clock -name clk -period $period \[get_ports clk_i\]"
# Reset is released long before the first instruction.
puts $f "set_false_path -from \[get_ports rst_ni\]"
close $f
read_xdc $xdc

synth_design -top mlkem_cop_synth_top -part $part -mode out_of_context \
  -flatten_hierarchy rebuilt -include_dirs $here/cva6
write_checkpoint -force $out/synth.dcp
report_utilization -file $out/synth_util.rpt
report_utilization -hierarchical -file $out/synth_util_hier.rpt
report_ram_utilization -file $out/synth_ram.rpt
report_timing_summary -file $out/synth_timing.rpt
report_timing -max_paths 10 -nworst 1 -unique_pins -file $out/synth_paths.rpt
puts "RESULT synth WNS [get_property SLACK [get_timing_paths]] period $period"

if {$synth_only eq ""} {
  opt_design
  place_design
  phys_opt_design
  route_design
  phys_opt_design
  write_checkpoint -force $out/route.dcp
  report_route_status -file $out/route_status.rpt
  report_utilization -file $out/route_util.rpt
  report_utilization -hierarchical -file $out/route_util_hier.rpt
  report_timing_summary -file $out/route_timing.rpt
  report_timing -max_paths 20 -nworst 1 -unique_pins -file $out/route_paths.rpt
  report_power -file $out/route_power.rpt
  set wns [get_property SLACK [get_timing_paths]]
  set whs [get_property SLACK [get_timing_paths -hold]]
  puts "RESULT route WNS $wns WHS $whs period $period Fmax [format %.1f [expr 1000.0 / ($period - $wns)]] MHz"
}
