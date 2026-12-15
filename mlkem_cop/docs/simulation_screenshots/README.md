# Simulation screenshots

All runs are Verilator 5.050 simulations of the RTL in this repository.

## Waveforms (GTKWave)

These come from the SoC model (`soc/`: CVA6 + co-processor + 256 KiB BRAM),
built with `WAVE=1 soc/build_soc_model.sh`. The trace covers one ML-KEM-768
Encaps (cycles 35,300 to 40,000 of `power_bench`, recorded with
`SAIF_FILE=encaps.fst SAIF_START=35300 SAIF_END=40000`). The time axis is at
the 25 MHz Artix-7 clock (40 ns per cycle), starting at the first traced cycle.

| File | Shows |
|---|---|
| `01_encaps_overview.png` | Whole Encaps (4,700 cycles): CV-X-IF issue/commit, work-queue level, both executor slots, the LSU, Keccak and poly unit busy signals, and AXI ownership. |
| `02_ntt_layers.png` | One NTT: all 7 layers (`m_q` 0 to 6), 16 steps each, rows read (`x_2`, `y_2`) and written (`nx`, `ny`), from `start_i` to `done_o` (124 cycles). |
| `02b_ntt_layer0_detail.png` | NTT layer 0 cycle by cycle: rows X = s and Y = s + 16 (`rx`, `ry`), lane 0's multiplier operands and result, and the write 9 cycles after the read. |
| `03_keccak_noise.png` | NOISE (CBD sampling, η = 2): SHAKE256 permutations at 2 rounds per cycle (`rnd_q`), bytes squeezed into the bit buffer (`sc_q`), and the 32 rows of eight coefficients written to the poly memory (`w_q`, `mem_wdata_o`). |
| `04_keccak_gena.png` | GENA (SampleNTT): absorb, then rejection sampling; `cc_q` accepted values in the buffer, `n_q` accepted so far, rows written to the poly memory. |
| `05_lsu_pload.png` | PLOAD: AXI read bursts, bit buffer, unpack/decompress stages, and rows written to the poly memory. |
| `06_lsu_pstore.png` | PSTORE: rows read from the poly memory, compress/pack, and AXI write bursts. |
| `07_dual_issue.png` | Dual issue: NTTs on the poly slot run while the memory slot runs Keccak NOISE sampling, with CV-X-IF instructions arriving and the slot hazard check. |

## Full ML-KEM simulation (GTKWave)

Whole-run trace of `power_bench` (ML-KEM-768 KeyGen, Encaps and Decaps, four
rounds, 112,476 cycles) on the same SoC model, recorded with
`SAIF_FILE=full.fst SAIF_START=0 Vmlkem_soc_top +MEM_INIT=pb3.hex` (34 MB, not
stored here; `tools/shots_full.py` produces the views). Cycle numbers are those
of `rdcycle`; 25 MHz clock, 40 ns per cycle.

| File | Shows |
|---|---|
| `20_full_run_all_rounds.png` | All four rounds of KeyGen / Encaps / Decaps, 0 to 4.5 ms: CV-X-IF issue, work-queue level, memory-side slot (opcode: 07 GENA, 08 NOISE, 02 PLOAD, 03 PSTORE, 05/06 KABSORB/KSQUEEZE), LSU, Keccak core, poly slot (09 NTT, 0A INTT, 0B BASEMUL, 0C PADD), AXI ownership. |
| `21_full_keygen.png` | KeyGen, cycles 30,328 to 35,387 (5,059 cycles). |
| `22_full_encaps.png` | Encaps, cycles 35,387 to 39,932 (4,545 cycles). |
| `23_full_decaps.png` | Decaps, cycles 39,932 to 47,914 (7,982 cycles), including the re-encryption and the final compare. |
| `24_full_one_round_keygen_encaps_decaps.png` | One round of the three operations in a row (17,586 cycles). |

## Test runs (terminal)

| File | Run |
|---|---|
| `10_soc_power_bench_run.png` | The SoC model running ML-KEM-768 from BRAM (`power_bench`): cycle windows of KeyGen/Encaps/Decaps, PASSED. |
| `11_unit_tb_poly.png` | Poly unit testbench (`hardware/tb/run_poly.sh`): NTT 124, INTT 140, BASEMUL 81, PADD 73 cycles, PASSED. |
| `12_unit_tb_keccak.png` | Keccak unit testbench (`hardware/tb/run_keccak.sh`). |
| `13_kem_bench_k2_k3_k4.png` | `kem_bench` on the CVA6 test harness for ML-KEM-512, -768 and -1024: cycles of KeyGen, Encaps and Decaps. |
| `14_nist_kat_100.png` | `phase6_kat`: the 100 NIST known-answer tests of ML-KEM-768 and the negative tests. |

`tools/shots.py` produces the waveform views (GTKWave on a virtual X display,
captured with `xwd`, converted by `tools/xwd2png.py`).
