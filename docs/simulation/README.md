# Whole-system simulation of ML-KEM-768 on Ara

Program: `apps/mlkem` (NIST KAT vector 0), run on CVA6 + Ara (2 lanes, VLEN 16384, PQC-only
build `config/pqc_min.mk`) in the Verilator model of the complete system.
Result: `RESULT: ML-KEM-768 on Ara PASS`, all outputs byte-exact against the NIST vectors
(`mlkem_kat0_console.log`: inputs d, z, m and outputs pk, sk, ct, ss).

## Waveform screenshots (GTKWave, PQC unit of lane 0, start of KeyGen)

| File | What it shows |
|---|---|
| `1_keygen_start_waveform.png` | The first VPQC instructions of KeyGen: SHA3-512 G, then SHAKE128 XOF and rejection sampling for each matrix entry. |
| `2_sha3_512_G_then_shake128_zoom.png` | One instruction in detail. `pqc_operand_i` carries the seed word `AA9476B0A035997C` (d = 7c9935a0 b07694aa …, little-endian); the FSM runs GATHER, COMPUTE, SCATTER; `pqc_result_wdata_o` returns ρ (`2DB100A998C02E16 …`), which the next instruction (SHAKE128 XOF) receives as its input. |
| `3_shake128_to_rejection_zoom.png` | SHAKE128 XOF scatters 105 words (`elem_cnt` 0x69), then VPQC_REJ gathers them and scatters the 65-word polynomial (`elem_cnt` 0x41). |

Signals: `state_q` (FSM), `op_q` (VPQC instruction), `elem_cnt` (word counter), `pqc_operand_*`
(words read from the register file), `comp_done`, `pqc_result_*` (words written back),
`pqc_vinsn_done_o`.

## Reproduce

```
make -C hardware verilate config=pqc_min buildpath=build_pqc_trace trace=1   # traced model
make -C apps bin/mlkem config=pqc_min                                        # program
bash cap.sh      # edit the paths inside; starts tracing when KeyGen begins, writes sim.fst
gtkwave -r gw.rc sim.fst -S show.tcl                                          # op.flt / state.flt name the values
```
`cap.sh` toggles tracing with SIGUSR1 so that only about 9 s of simulation (the first 10 PQC
instructions) are recorded; tracing the whole 400k-cycle run is not needed.
