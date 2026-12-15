#!/bin/bash
# Run the ML-KEM program on the traced model and record the waveform from the start of KeyGen.
W=/tmp/claude-1000/s/516696776535/scratchpad/wave; cd $W; rm -f sim.fst t.vcd run.log
stdbuf -oL /home/mohit/Desktop/Anuj/ara/hardware/build_pqc_trace/verilator/Vara_tb_verilator -l ram,$W/mlkem_kat0,elf > run.log 2>&1 &
P=$!
for i in $(seq 1 2400); do grep -q "^vector kat_vec_0" run.log && break; sleep 0.05; done
kill -USR1 $P; sleep 9; kill -USR1 $P; sleep 3; kill $P
echo CAPTURE_DONE
