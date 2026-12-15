# run_full.tcl -- simulate ML-KEM-768 on the whole system in Vivado (xsim).
#
# GUI:   open Vivado; in the Tcl Console:
#          cd <ara>/hardware/tb/pqc/vivado_full
#          source run_full.tcl
# Batch: vivado -mode batch -source run_full.tcl
#
# The program prints over the UART into the Tcl Console (and simulate.log):
# the KeyGen inputs d, z and outputs pk, sk; the Encaps input m and outputs
# ct, ss; the Decaps output ss; the comparison of each with the NIST KAT; the
# cycle counts; and "RESULT: ML-KEM-768 on Ara PASS".

set here [file dirname [file normalize [info script]]]
create_project -force mlkem_full $here/mlkem_full_proj -part xcu250-figd2104-2-e

source $here/sim_files.tcl
# The PQC blocks are .v files that use SystemVerilog constructs
set_property file_type SystemVerilog [get_files *.v]

add_files -fileset sim_1 -norecurse [list $here/tb_ara_vivado.sv $here/mlkem_kat0.mem]
set_property top tb_ara_vivado [get_filesets sim_1]
set_property top_lib xil_defaultlib [get_filesets sim_1]
set_property -name {xsim.simulate.runtime} -value {0} -objects [get_filesets sim_1]
set_property -name {xsim.elaborate.debug_level} -value {typical} -objects [get_filesets sim_1]
update_compile_order -fileset sim_1

launch_simulation

# Waveform (GUI): instruction stream into Ara and the lane-0 PQC unit
if {$rdi::mode eq "gui"} {
  set ara  /tb_ara_vivado/dut/i_ara_soc/i_system/i_ara
  set pqc  $ara/gen_lanes\[0\]/i_lane/i_vfus/i_vfu_pqc
  add_wave_divider "clock / reset"
  add_wave /tb_ara_vivado/clk /tb_ara_vivado/rst_n /tb_ara_vivado/cycles
  add_wave_divider "CVA6 -> Ara (accelerator request)"
  add_wave $ara/acc_req_i
  add_wave_divider "PQC unit, lane 0"
  add_wave $pqc/vfu_operation_valid_i $pqc/op_q $pqc/state_q $pqc/elem_cnt
  add_wave -radix hex $pqc/pqc_operand_i $pqc/pqc_operand_valid_i
  add_wave $pqc/pqc_result_req_o $pqc/pqc_result_gnt_i
  add_wave -radix hex $pqc/pqc_result_addr_o $pqc/pqc_result_wdata_o
  add_wave $pqc/pqc_vinsn_done_o
}
run all
