# ML-KEM co-processor for CVA6

A loosely coupled ML-KEM (FIPS 203) co-processor attached to the CVA6 RISC-V
core through CV-X-IF. CVA6 runs the KEM control flow in C and issues coarse
custom-0 instructions (Keccak, sampling, NTT/INTT/BASEMUL, packing); the
co-processor has its own polynomial memory and AXI master. This branch is
independent of the Ara work on `main`.

Full specification, measured cycles and status: [mlkem_cop/docs/SPEC.md](mlkem_cop/docs/SPEC.md).

## Status

- Phase 10 (vector co-processor in the style of VPQC: 8 butterfly lanes, Keccak at
  two rounds per cycle, two instructions in flight) passes every CVA6 test and
  100/100 NIST KATs. ML-KEM-768 on CVA6: KeyGen 5,013 / Encaps 4,548 /
  Decaps 7,984 cycles.
- FPGA implementation (Vivado 2022.2, place and route):
  - CVA6 + co-processor meets 25 MHz on Artix-7 200T and 66.7 MHz on Alveo U250.
  - Co-processor alone reaches 65 MHz on Artix-7 and 252 MHz on U250.
- SoC with on-chip memory (`mlkem_cop/soc`): CVA6, co-processor, AXI crossbar,
  256 KiB BRAM and a UART. It runs ML-KEM from BRAM in simulation and meets
  25 MHz (Artix-7) and 66.7 MHz (U250). Power is computed from SAIF switching
  activity recorded while ML-KEM runs.

## Documents

| File | Content |
|---|---|
| [docs/reports/MLKEM_CoProcessor_Figures.pdf](mlkem_cop/docs/reports/MLKEM_CoProcessor_Figures.pdf) | architecture figures (system, lane, multiplier, NTT dataflow, Keccak and samplers, LSU and encoding) with detailed appendix pages |
| [docs/reports/MLKEM_SoC_Power_GOPS.pdf](mlkem_cop/docs/reports/MLKEM_SoC_Power_GOPS.pdf) | SoC with on-chip memory: power from ML-KEM switching activity, GOPS, energy per operation, comparison with published designs |
| [docs/reports/Phase10_Implementation_vs_Papers.pdf](mlkem_cop/docs/reports/Phase10_Implementation_vs_Papers.pdf) | implementation results compared with published designs |
| [docs/reports/Phase10_vs_VPQC.pdf](mlkem_cop/docs/reports/Phase10_vs_VPQC.pdf) | design comparison with VPQC |
| [docs/reports/Ara_vs_CoProcessor.pdf](mlkem_cop/docs/reports/Ara_vs_CoProcessor.pdf) | the co-processor against the Ara vector unit of `main` |
| [docs/simulation_screenshots](mlkem_cop/docs/simulation_screenshots) | GTKWave views of an ML-KEM-768 Encaps on the SoC (NTT, Keccak, samplers, LSU, dual issue) and terminal runs of the tests (100/100 KATs, KEM benchmark, unit testbenches) |
| [docs/vivado_screenshots](mlkem_cop/docs/vivado_screenshots) | Vivado GUI views of the implemented designs (placement, timing, utilization, power) |

## Layout

| Path | Content |
|---|---|
| `mlkem_cop/hardware/src` | co-processor RTL |
| `mlkem_cop/hardware/tb` | unit testbenches (poly unit, Keccak unit) |
| `mlkem_cop/sw` | driver header, `mlkem.h` API on the co-processor, tests, host emulator |
| `mlkem_cop/scripts` | run one test or the regression on CVA6 in Verilator |
| `mlkem_cop/synth` | Vivado out-of-context synthesis and implementation flow |
| `mlkem_cop/soc` | SoC with BRAM and UART: RTL, Verilator model, Vivado and power scripts |
| `mlkem_cop/power` | SAIF tracing of the test harness, SAIF name remapping for Vivado |
| `mlkem_cop/docs/figures` | Python (reportlab) sources of the architecture figures |
| `mlkem_c` | C reference implementation (used by the tests) |
| `pqc_cva6/cva6-mlkem.patch` | changes to CVA6, including the new `mlkem_cv64a6` target |
| `pqc_cva6/config` | tool settings for CVA6's cook.py flow |

## Setup

The scripts expect CVA6 at `pqc_cva6/cva6` next to `mlkem_cop`:

```
git clone https://github.com/openhwgroup/cva6.git pqc_cva6/cva6
cd pqc_cva6/cva6
git checkout 58429edca
git apply ../cva6-mlkem.patch
```

Then install the CVA6 dependencies as described by CVA6 (Verilator 5.050 under
`pqc_cva6/tools/verilator-v5.050`, a RISC-V GCC; set `TOOLS_PATH` in
`pqc_cva6/config/compiler.yml` to it).

## Run

From `mlkem_cop/`:

```
scripts/run_test.sh phase1_test --build   # build the Verilator model, run one test
scripts/regress.sh                        # all tests and 100 KATs, 3 at a time
hardware/tb/run_poly.sh                   # poly unit testbench (seconds)
hardware/tb/run_keccak.sh                 # Keccak unit testbench
cd sw/host && make kat                    # KATs on the host with the instruction emulator
```

A test passes only if it prints its own `PASSED` line; the harness line
`*** SUCCESS ***` is also printed for runs that were killed.
