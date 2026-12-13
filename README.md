# ML-KEM co-processor for CVA6

A loosely coupled ML-KEM (FIPS 203) co-processor attached to the CVA6 RISC-V
core through CV-X-IF. CVA6 runs the KEM control flow in C and issues coarse
custom-0 instructions (Keccak, sampling, NTT/INTT/BASEMUL, packing); the
co-processor has its own polynomial memory and AXI master. This branch is
independent of the Ara work on `main`.

Full specification, measured cycles and status: [mlkem_cop/docs/SPEC.md](mlkem_cop/docs/SPEC.md).

## Status

- Phases 1-8 pass in CVA6 Verilator simulation: 100/100 NIST KATs for
  ML-KEM-768, KATs with interrupts on, and the unit tests of every instruction.
  KeyGen 10,107 / Encaps 10,553 / Decaps 16,702 CPU cycles.
- Phase 9 (synthesis) is in progress. The poly unit and the load/store unit
  were pipelined for timing; the poly unit passes its unit testbench, but the
  full CVA6 regression has not yet been rerun on these two changes.

## Layout

| Path | Content |
|---|---|
| `mlkem_cop/hardware/src` | co-processor RTL |
| `mlkem_cop/hardware/tb` | unit testbenches (poly unit, Keccak unit) |
| `mlkem_cop/sw` | driver header, `mlkem.h` API on the co-processor, tests, host emulator |
| `mlkem_cop/scripts` | run one test or the regression on CVA6 in Verilator |
| `mlkem_cop/synth` | Vivado out-of-context synthesis flow |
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
