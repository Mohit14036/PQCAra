# Out-of-context synthesis and place & route of the ML-KEM SoC (mlkem_soc_top:
# CVA6 + co-processor + 256 KiB on-chip memory + UART), program preloaded.
#
# Usage: vivado -mode batch -source soc_synth.tcl -tclargs \
#          <part> <period_ns> <outdir> <program.hex> [flow]
#   flow: default    the flow of synth/sys_synth.tcl
#         power      default + power_opt_design (clock-enable gating of
#                    registers and BRAM) before placement
#         explore    Explore directives in place/route/phys_opt, for Fmax
# Sources: tree/ as staged by synth/stage_sys.sh (sys_files.txt, sys_inc.txt)
# plus soc/*.sv in tree/soc.
lassign $argv part period out hex flow
if {$flow eq ""} { set flow default }
set here [file normalize [file dirname [info script]]]
set cva6 $here/tree/pqc_cva6/cva6
file mkdir $out
set_param general.maxThreads 6
set_part $part

set f [open $here/sys_files.txt]; set files [split [string trim [read $f]] "\n"]; close $f
set f [open $here/sys_inc.txt];   set incs  [split [string trim [read $f]] "\n"]; close $f
set srcs {}
foreach p $files { lappend srcs $here/tree/$p }
foreach p {mlkem_soc_bram.sv mlkem_soc_uart.sv mlkem_soc_top.sv} { lappend srcs $here/tree/soc/$p }
set incdirs {}
foreach d $incs { lappend incdirs $cva6/$d }

set regs $cva6/vendor/pulp-platform/common_cells/include/common_cells/registers.svh
read_verilog -sv $regs
set_property -dict {file_type {Verilog Header} is_global_include 1} [get_files $regs]
read_verilog -sv $srcs

# UART at 115200 baud from this clock.
set udiv [expr {int(round(1000.0 / $period * 1e6 / 115200))}]
set xdc $out/clock.xdc
set fh [open $xdc w]
puts $fh "create_clock -name clk -period $period \[get_ports clk_i\]"
puts $fh "set_false_path -from \[get_ports rst_ni\]"
puts $fh "set_false_path -to \[get_ports uart_tx_o\]"
close $fh
read_xdc $xdc

synth_design -top mlkem_soc_top -part $part -mode out_of_context \
  -flatten_hierarchy rebuilt -include_dirs $incdirs \
  -generic "InitFile=\"[file normalize $hex]\"" -generic UartDiv=$udiv
write_checkpoint -force $out/synth.dcp
report_utilization -file $out/synth_util.rpt
report_utilization -hierarchical -hierarchical_depth 4 -file $out/synth_util_hier.rpt
report_ram_utilization -file $out/synth_ram.rpt
puts "RESULT synth WNS [get_property SLACK [get_timing_paths]] period $period"

if {$flow eq "explore"} {
  opt_design -directive Explore
  place_design -directive Explore
  phys_opt_design -directive AggressiveExplore
  route_design -directive Explore
  phys_opt_design -directive AggressiveExplore
} else {
  opt_design
  if {$flow eq "power"} {
    # The default fan-in/fan-out limit makes power_opt_design give up on this
    # design ("Too many TFIs and TFOs") and Vivado 2022.2 then crashes.
    set_param pwropt.maxFaninFanoutToNetRatio 100000
    power_opt_design
  }
  place_design
  phys_opt_design
  route_design
  phys_opt_design
}
write_checkpoint -force $out/route.dcp
report_route_status -file $out/route_status.rpt
report_utilization -file $out/route_util.rpt
report_utilization -hierarchical -hierarchical_depth 4 -file $out/route_util_hier.rpt
report_timing_summary -file $out/route_timing.rpt
report_timing -max_paths 20 -nworst 1 -unique_pins -file $out/route_paths.rpt
report_power -file $out/route_power_vectorless.rpt
report_power -hierarchical_depth 4 -file $out/route_power_vectorless_hier.rpt
set wns [get_property SLACK [get_timing_paths]]
set whs [get_property SLACK [get_timing_paths -hold]]
puts "RESULT route WNS $wns WHS $whs period $period Fmax [format %.1f [expr 1000.0 / ($period - $wns)]] MHz flow $flow"
