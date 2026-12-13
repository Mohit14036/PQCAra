# Kyber / ML-KEM-768 on Ara — how to run

This fork adds a post-quantum (Kyber / ML-KEM-768, FIPS 203) vector functional
unit, `vfu_pqc`, to the Ara RISC-V vector processor, with 29 custom `VPQC_*`
vector opcodes. The full KeyGen / Encaps / Decaps flow runs as vector
instructions on the real `lane.sv` datapath.

For a detailed walk-through of the architecture and the execution flow of a
single VPQC instruction, read [`PQC_ARCHITECTURE.md`](PQC_ARCHITECTURE.md).
For the performance work — profiling, the parallelism and scheduling
optimizations applied to each algorithm, and the configuration table — read
[`PQC_OPTIMIZATION.md`](PQC_OPTIMIZATION.md).
For the diagrams, open [`MLKEM768_Ara_Architecture.html`](MLKEM768_Ara_Architecture.html)
in a browser. For a shorter integration summary, see
[`hardware/tb/pqc/ARA_INTEGRATION.md`](hardware/tb/pqc/ARA_INTEGRATION.md).

## Prerequisites

| Tool | Used for | Notes |
|------|----------|-------|
| Icarus Verilog (`iverilog` ≥ 11, `-g2012`) | standalone block / KEM / NIST-KAT tests | `sudo apt install iverilog` |
| Verilator | lane-level simulation of the real `lane.sv` | expected at `install/verilator/bin/verilator` (build with `make verilator` from the repo root, or point `$VERILATOR` at your own) |
| Python 3 + `kyber-py` + `pycryptodome` | generating NIST KAT vectors | `pip install kyber-py pycryptodome` |
| RISC-V GCC toolchain | full-chip `riscv-tests` regression only | `make toolchain-gcc` from the repo root |
| Yosys (optional) | per-block area and logic depth (`synth_block_area.sh`) | e.g. from [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build); set `$YOSYS` if not on `PATH` |

All commands below are run from the repository root.

## Layout

```
hardware/src/lane/vfu_pqc.sv          the PQC vector functional unit
hardware/src/pqc/*.v                  26 verified Kyber primitive blocks
hardware/include/pqc_config.vh        performance options (defaults = recommended config)
hardware/tb/pqc/                      lane-level testbenches + run_lane_sim.sh,
                                      run_config_sweep.sh, synth_block_area.sh
kyber_kem_hardware/kyber_package/     standalone Kyber RTL, reference, vectors, scripts
```

## 0. Guided demo (start here)

Shows the ML-KEM-768 input/output contract, the actual input and expected
output bytes for one NIST KAT vector, a live RTL run, and a negative control
that deliberately fails to prove the comparison is real:

```bash
cd kyber_kem_hardware/kyber_package
python3 scripts/demo_mlkem.py 0        # any index 0..99
```

Needs only `iverilog`. Takes about a minute.

## 1. Standalone primitive block tests (Icarus)

Behavioral checks of each primitive block (Keccak, NTT, Montgomery, …) against
a reference:

```bash
bash kyber_kem_hardware/kyber_package/scripts/run_legacy_block_tests.sh
```

## 2. KEM top-level tests (Icarus)

Standalone keygen / encaps / decaps / full-loop RTL over the bundled vectors:

```bash
bash kyber_kem_hardware/kyber_package/scripts/run_kem_top_tests.sh
```

## 3. Generate the 100 NIST KAT vectors

Uses the NIST AES-256 CTR-DRBG and the `kyber-py` FIPS 203 reference to write
`vectors/vecs_kemtop_nist/kat_vec_{0..99}.txt`:

```bash
python3 kyber_kem_hardware/kyber_package/scripts/gen_nist_kat_100.py 100
```

(100 pre-generated vectors are already included in the repo.)

## 4. NIST KAT — standalone RTL (Icarus)

Run all 100 vectors through the chained keygen→encaps→decaps RTL:

```bash
cd kyber_kem_hardware/kyber_package
W=$(mktemp -d)
iverilog -g2012 -o "$W/fullloop.vvp" verilog/*.v testbench/tb_kem_fullloop.sv
for v in vectors/vecs_kemtop_nist/kat_vec_*.txt; do
  vvp "$W/fullloop.vvp" +vec="$v" | grep RESULT
done
cd -
```

## 5. Lane op tests on the real `lane.sv` (Verilator)

`run_lane_sim.sh <testbench> [--trace] [+plusargs]` builds the real lane
hierarchy (first run compiles; later runs are incremental) and simulates it:

```bash
# single-op datapath checks
bash hardware/tb/pqc/run_lane_sim.sh tb_lane_vpqc_montmul
bash hardware/tb/pqc/run_lane_sim.sh tb_lane_vpqc_pqc_full
```

## 6. Full ML-KEM-768 on the real `lane.sv` (Verilator)

Runs KeyGen → Encaps → Decaps (plus two tampered-ciphertext rejection checks)
as `VPQC_*` vector-instruction sequences on the real lane, byte-exact vs the
reference. Pass a vector with `+vec=`:

```bash
bash hardware/tb/pqc/run_lane_sim.sh tb_lane_kem_program \
  "+vec=$PWD/kyber_kem_hardware/kyber_package/vectors/vecs_kemtop_nist/kat_vec_0.txt"
```

### All 100 NIST KAT vectors on the real lane

Build once, then run the vectors in parallel:

```bash
NIST=$PWD/kyber_kem_hardware/kyber_package/vectors/vecs_kemtop_nist
bash hardware/tb/pqc/run_lane_sim.sh tb_lane_kem_program "+vec=$NIST/kat_vec_0.txt" >/dev/null
BIN=/tmp/pqc_lane_sim/tb_lane_kem_program/obj/tb_lane_kem_program
seq 0 99 | xargs -P"$(nproc)" -I{} sh -c \
  "\"$BIN\" \"+vec=$NIST/kat_vec_{}.txt\" | grep -q 'RESULT:.*PASS' && echo 'PASS {}' || echo 'FAIL {}'"
```

## 7. Performance configurations

The unit's parallelism is set at build time by six options in
`hardware/include/pqc_config.vh` (butterflies per NTT cycle, Keccak rounds
per cycle, basemul parallelism, streaming of per-coefficient ops, and two
packing options). The defaults are the recommended configuration. Every option
changes latency and area, never results. Details and the full measured table
are in [`PQC_OPTIMIZATION.md`](PQC_OPTIMIZATION.md).

```bash
NIST=$PWD/kyber_kem_hardware/kyber_package/vectors/vecs_kemtop_nist

# another configuration; +prof prints every instruction's latency
PQC_DEFINES="+define+PQC_NTT_BF=32" WORK=/tmp/pqc_cfg/bf32 \
  bash hardware/tb/pqc/run_lane_sim.sh tb_lane_kem_program "+vec=$NIST/kat_vec_0.txt" +prof

# build several configurations, check the NIST vectors, print the cycle table
bash hardware/tb/pqc/run_config_sweep.sh

# area and logic depth of one block (needs Yosys, e.g. OSS CAD Suite)
bash hardware/tb/pqc/synth_block_area.sh ntt_fwd -DPQC_NTT_BF=16
```

## 8. Full-chip Ara regression (optional)

Confirms the integration introduces no regressions in the base RVV test suite
(requires the RISC-V GCC toolchain; takes a while):

```bash
cd hardware
make verilate
make riscv_tests_simv
cd -
```

## 9. ML-KEM-768 on the whole Ara system (CVA6 + Ara + PQC unit)

Sections 1-8 drive one lane from a testbench. This section runs ML-KEM as a
real program: CVA6 fetches and issues every instruction, Ara's dispatcher and
sequencer decode them, and the PQC unit in each lane executes them.

- **Encoding.** Each `VPQC_*` operation is one 32-bit R-type word in the RISC-V
  custom-1 opcode (`0x2b`): `funct7` = operation index (0..28, the order of
  `VPQC_*` in `ara_op_e`), `rs2`/`rs1`/`rd` = first source / second source /
  destination *vector* register. The element count is `vl` (SEW = 64).
  Decoded in `cva6_accel_first_pass_decoder.sv` and `ara_dispatcher.sv`.
- **Configuration.** `config/pqc.mk`: 2 lanes, VLEN 16384 (the 2400-byte
  secret key must fit in one lane's slice of a register group).
- **Program.** `apps/mlkem/main.c` (sequence identical to the lane-level
  program: 58 / 61 / 77 VPQC instructions for KeyGen / Encaps / Decaps);
  `apps/mlkem/vpqc.h` holds the instruction wrappers. The unit works on a whole
  object inside one lane, so every lane is given the same data (word *k* at
  index `k*NR_LANES + lane`).

```bash
make -C hardware verilate config=pqc buildpath=build_pqc
python3 apps/mlkem/tools/gen_vec.py kyber_kem_hardware/kyber_package/vectors/vecs_kemtop_nist/kat_vec_0.txt > apps/mlkem/vec.h
make -C apps bin/mlkem config=pqc
(cd hardware && build_pqc/verilator/Vara_tb_verilator -l ram,../apps/bin/mlkem,elf)
apps/mlkem/tools/run_kat.sh 0 99 6        # all 100 NIST vectors, 6 in parallel
```

the CVA6 retirement trace, `trace_hart_0.dasm`, between marker no-ops):

| Phase | Cycles |
|-------|-------:|
| KeyGen | 30,630 |
| Encaps | 30,856 |
| Decaps | 41,250 |

Objects stay in the lane layout between instructions (`vpqc_op` loads its
operands, issues the instruction and stores the result in place), so the CPU
copy loops of the first version are gone: scalar instructions per KeyGen fell
from about 52,000 to about 2,300. Only vector 0 has been run on the whole
system; per-phase instruction counts were measured on the earlier copy-based
version and are not repeated here.

Notes: the cycle counts exclude the correctness checks (serial-port output).
`PQC_STANDALONE_OPS=0` (in `pqc_config.vh`) leaves out the stand-alone
`VPQC_KECCAKPERM` / `VPQC_POLYMUL` instructions; the ML-KEM program does not use
them. The full-chip run above used the default (`1`); with `0` the lane-level KAT
sweep passes 100/100 but the full chip was not re-simulated.
`apps/mlkem/tools/run_kat.sh` runs other vectors on the whole system; a full
100-vector whole-system run has not been completed yet.

## Expected results

| Suite | Tool | Result |
|-------|------|--------|
| Primitive block tests | Icarus | 28 / 28 PASS |
| KEM top-level tests (6 vectors) | Icarus | 24 / 24 PASS |
| NIST KAT 100 — standalone RTL | Icarus | 100 / 100 PASS |
| Lane op tests (5 ops) | Verilator, real `lane.sv` | PASS, bit-exact |
| NIST KAT 100 — real lane (3-stage) | Verilator, real `lane.sv` | 100 / 100 PASS |
| Ara `riscv-tests` regression | Verilator | 272 / 272 PASS |
| NIST KAT vector 0 -- whole Ara system (CVA6 + Ara + PQC), real VPQC instructions | Verilator, `ara_tb` | PASS (other vectors not yet run) |

## Metrics

### Code added

Measured with `git diff --numstat` against `upstream/main` (the point this
fork branched from).

| File | Lines added | Lines removed |
|---|---:|---:|
| `hardware/src/lane/vfu_pqc.sv` (new file) | 467 | 0 |
| `hardware/src/lane/operand_queues_stage.sv` | 73 | 1 |
| `hardware/src/lane/lane_sequencer.sv` | 54 | 3 |
| `hardware/src/lane/vector_fus_stage.sv` | 49 | 0 |
| `hardware/src/lane/operand_requester.sv` | 44 | 6 |
| `hardware/src/lane/lane.sv` | 41 | 0 |
| `hardware/include/ara_pkg.sv` | 40 | 5 |
| `Bender.yml` | 28 | 0 |
| `hardware/src/ara_sequencer.sv` | 15 | 0 |
| `hardware/src/ara.sv` | 3 | 0 |
| `hardware/include/pqc_config.vh` (new file) | 69 | 0 |
| **Total touching Ara's own RTL** | **883** | **15** |

Plus, outside Ara's core tree:

| Area | Lines / files |
|---|---:|
| 26 Kyber primitive blocks (`hardware/src/pqc/*.v`) | 3,556 lines |
| Lane-level testbenches (`hardware/tb/pqc/*.sv`) | 2,334 lines |
| Standalone Kyber package RTL (`kyber_kem_hardware/kyber_package/verilog/*.v`, 34 files) | 4,165 lines |

The integration itself — the part that teaches Ara's lane datapath about
`VFU_Pqc` — is 347 added lines across 9 existing files, plus the new
467-line functional unit and its 69-line configuration header. It does not touch `ara_dispatcher.sv` (see the
"known gaps" note below and [`PQC_ARCHITECTURE.md`](PQC_ARCHITECTURE.md) §2).

### Cycle counts (real `lane.sv`, Verilator, `NrLanes=2`, `VLEN=65536`)

Measured on NIST KAT vector 0; varies by ≤0.04% across vectors (see
[`PQC_ARCHITECTURE.md`](PQC_ARCHITECTURE.md) §9 for why — it's rejection
sampling against a public seed, not a secret-dependent timing channel).

| Stage | Vector instructions | Original datapath | **Default configuration** | Fastest measured |
|---|---:|---:|---:|---:|
| KeyGen | 58 | 20,808 | **9,553** | 7,901 |
| Encaps | 61 | 22,090 | **10,449** | 8,398 |
| Decaps | 77 | 30,624 | **13,248** | 10,599 |
| **Full round trip** | **196** | **73,522** | **33,250 (2.21×)** | **26,898 (2.73×)** |

All three pass 100/100 NIST KAT vectors. The default is also smaller than the
original in logic (−8% LUT-eq) and flip-flops (−34%), paying in hardware
multipliers (508 vs. 118). The per-algorithm breakdown, the
25-configuration table, area per block, and why the default is not the fastest
configuration are in [`PQC_OPTIMIZATION.md`](PQC_OPTIMIZATION.md).

These are **serialized latencies** (one instruction dispatched, awaited, then
the next issued — no pipelined overlap), not a throughput figure. Block-level
synthesis exists (Yosys, ECP5) but no timing closure, so there is no clock
frequency and therefore no defensible ops/second number; see §9 of the
architecture doc for the full set of caveats (unmeasured pipelined issue,
`vle`/`vse` modeled rather than real, single-lane only). With the current
instruction set, data movement through the VRF port sets a floor of ~22,239
cycles that no compute-side optimization can beat.

### Known gaps

- **No RISC-V instruction encoding or `ara_dispatcher.sv` decode** for the 29
  `VPQC_*` opcodes — the integration is real from the vector sequencer down,
  but nothing turns a 32-bit instruction word into a PQC dispatch yet. You
  cannot run this from compiled C today.
- **No timing closure** — per-block area and logic depth come from Yosys
  (ECP5); there is no place-and-route timing, power, or ASIC data.
- **No masking or reduction support** on `VFU_Pqc` operand requests.
- **Pipelined issue depth (`PqcInsnQueueDepth = 4`) is unexercised** by the
  cycle counts above.
- The two tampered-ciphertext KAT checks both land in the ciphertext's
  960-byte `u` region; the 128-byte `v` region is never tampered despite the
  testbench's "tampered v-part" label.

Full detail on all of these: [`PQC_ARCHITECTURE.md`](PQC_ARCHITECTURE.md) §11.

## References

- **FIPS 203**, *Module-Lattice-Based Key-Encapsulation Mechanism Standard*,
  NIST, 2024 — the ML-KEM-768 specification this RTL implements.
- **NIST SP 800-90A**, *Recommendation for Random Number Generation Using
  Deterministic Random Bit Generators* — the AES-256 CTR-DRBG (no derivation
  function) used by `gen_nist_kat_100.py` to generate the 100 Known-Answer-Test
  seeds, matching the procedure NIST's own KAT tooling uses.
- [`kyber-py`](https://github.com/GiacomoPope/kyber-py) 1.2.0 — the pure-Python
  FIPS 203 reference implementation the expected KAT outputs are checked
  against (an implementation independent of this RTL).
- `pycryptodome` 3.23.0 — supplies the AES-256 primitive the CTR-DRBG is built
  on.
- Icarus Verilog 11.0 (`-g2012`) and Verilator 5.047 — the two simulators used
  throughout; see the Prerequisites table above.
- [Ara](https://github.com/pulp-platform/ara) — the base RISC-V vector
  processor this work is integrated into; see the root
  [`README.md`](README.md) for the upstream project's own publications.
