# run_demo.tcl -- create a Vivado project for the PQC demo testbench and run it.
#
# GUI:   open Vivado, then in the Tcl Console:
#          cd <ara>/hardware/tb/pqc/vivado_demo
#          source run_demo.tcl
# Batch: vivado -mode batch -source run_demo.tcl
#
# The simulation prints input, output, expected value and PASS/FAIL for each
# test in the Tcl Console; in the GUI the waveform window shows the signals.

set here [file dirname [file normalize [info script]]]
set src  [file normalize $here/../../../src/pqc]
set inc  [file normalize $here/../../../include]

create_project -force pqc_demo $here/pqc_demo_proj -part xcu250-figd2104-2-e
add_files -norecurse [list $src/keccak_sponge.v $src/keccak_f1600.v $src/ntt_fwd.v $src/montgomery_reduce.v]
set_property include_dirs $inc [get_filesets sources_1]
# the PQC sources use SystemVerilog constructs (typedef enum, casts)
set_property file_type SystemVerilog [get_files *.v]
add_files -fileset sim_1 -norecurse [list $here/tb_pqc_demo.sv $here/ntt_in.mem $here/ntt_expected.mem]
set_property include_dirs $inc [get_filesets sim_1]
set_property top tb_pqc_demo [get_filesets sim_1]
set_property -name {xsim.simulate.runtime} -value {0} -objects [get_filesets sim_1]
update_compile_order -fileset sim_1

launch_simulation

# Waveform: control signals, inputs and outputs of each test
if {[llength [info commands add_wave]] && $rdi::mode eq "gui"} {
  add_wave_divider "clock / reset"
  add_wave /tb_pqc_demo/clk /tb_pqc_demo/rst_n
  add_wave_divider "Test 1: SHA3-256(abc)"
  add_wave /tb_pqc_demo/sha256_start /tb_pqc_demo/sha256_done
  add_wave -radix hex /tb_pqc_demo/MSG_ABC /tb_pqc_demo/sha256_out
  add_wave_divider "Test 2: SHA3-512(abc)"
  add_wave /tb_pqc_demo/sha512_start /tb_pqc_demo/sha512_done
  add_wave -radix hex /tb_pqc_demo/sha512_out
  add_wave_divider "Test 3: NTT"
  add_wave /tb_pqc_demo/ntt_start /tb_pqc_demo/ntt_done
  add_wave -radix dec /tb_pqc_demo/ntt_in_c0 /tb_pqc_demo/ntt_in_c1 /tb_pqc_demo/ntt_out_c0 /tb_pqc_demo/ntt_out_c1
  add_wave -radix hex /tb_pqc_demo/ntt_in /tb_pqc_demo/ntt_out
  add_wave /tb_pqc_demo/u_ntt/layer_r
}
run all
