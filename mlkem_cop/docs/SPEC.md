# ML-KEM Co-processor for CVA6 — Specification

Status: Phases 1-8 pass in CVA6 Verilator simulation, 2026-12-10; not synthesized. Target: ML-KEM-768 (K=3) first, K=2/4 as a later option.

Base: CVA6 only (`pqc_cva6/cva6`, commit 58429edca), using its own SoC
(`corev_apu`), its CV-X-IF port and the `fpga_linux_cv64a6` configuration.
Nothing is taken from Ara.

## 1. Goal

A co-processor attached to CVA6 that runs the expensive ML-KEM kernels
(Keccak, sampling, NTT, polynomial arithmetic, packing) on a local polynomial
memory. CVA6 keeps the FIPS 203 control flow in C and issues coarse-grained
custom instructions. Control is a **simple in-order executor**: one instruction
runs at a time, so there are no hazards to track. Overlap between units is a
later optimization (Section 9).

## 2. Profile of the reference C code

Host build of `mlkem_c/mlkem.c`, per KeyGen + Encaps + Decaps.
Call counts are exact (gprof); times are from timing each kernel in isolation
(`sw/profile`, `make run`). Total measured run: 625 µs; sum of kernels: 654 µs.

| Kernel | Calls | Share of time |
|---|---:|---:|
| `keccak_f1600` | 140.2 | **62 %** |
| `ntt` | 15 | 10 % |
| `invntt` | 9 | 7 % |
| `basemul_acc` | 36 | 7 % |
| `cbd` | 20 | 5 % |
| `encode` + `decode` | 15 + 18 | 5 % |
| `compress` + `decompress` | 2304 + 1536 | 4 % |
| `poly_add` / `poly_sub` | 13 | 1 % |

Conclusions:
- Keccak is the first unit to build. On its own it caps software speed-up at ~2.6x.
- Keccak + NTT/basemul covers ~86 %; everything listed covers ~100 %, so the
  remaining C glue (byte copies, hashing setup) is small.
- The host shares are a guide. Cycle counts on CVA6 (in-order, no SIMD) must be
  measured with `mcycle` in Verilator before final numbers are reported.

## 3. System integration

```
            CV-X-IF (issue / register / commit / result)
  CVA6 ─────────────────────────────────────────────► Decoder ──► Executor (FSM, in order)
   │                                                                   │
   │ AXI (D$ write-through)                     ┌──────────┬───────────┼──────────┬──────────┐
   ▼                                            ▼          ▼           ▼          ▼          ▼
 AXI xbar ◄──────── AXI master ◄──────────── LSU      Keccak unit   Sampler    NTT/Poly    Packer
   │                                            └──────────┴─────┬─────┴──────────┴──────────┘
  DRAM                                                   Poly memory (32 slots)
```

### 3.1 Base configuration
`config/target/fpga_linux_cv64a6/rtl_cfg_pkg.sv` already provides everything
the co-processor needs:

| Setting | Value | Used for |
|---|---|---|
| `CvxifEn` | 1 | instruction interface to the co-processor |
| `RVZiCbom` | 1 | `cbo.clean` / `cbo.inval` for coherency (3.3) |
| `CacheWritePolicy` | `CACHE_WT` | CPU stores reach memory without write-back |
| Cached region | `0x8000_0000`, 1 GiB | DRAM |

### 3.2 Interface: CV-X-IF
CVA6 exposes **CV-X-IF** (`core/cvxif_fu.sv`). In `corev_apu/src/ariane.sv`
the block `gen_cvxif` instantiates `cvxif_example_coprocessor`; the ML-KEM
co-processor takes its place with the same `cvxif_req_t` / `cvxif_resp_t`
ports plus an AXI master port.

Rules that follow from CV-X-IF:
- **Issue is speculative.** An instruction may be killed after issue. The
  co-processor must not start anything with side effects (memory writes, slot
  writes, Keccak state) until it sees `commit_valid` with `commit_kill = 0`
  for that instruction id.
- Source registers arrive on the register interface; rs1 and rs2 are used.
- Only `PSYNC`, `PSTAT` and `PRDC` write back to `rd`. All other instructions
  are accepted with `writeback = 0` and acknowledged on the result interface
  as soon as they are queued (queue depth 8), so CVA6 retires them at once.
  CVA6 needs one result per accepted instruction, so the acknowledge is
  mandatory.
- Stock CVA6 sends the commit in the issue cycle
  (`cvxif_issue_register_commit_if_driver.sv`). An instruction flushed later
  (interrupt, or an exception of an older instruction) would then run twice,
  which corrupts `BASEMUL` with `acc`, `KABSORB` and in-place `NTT`. For
  `COPRO_MLKEM`, `core/cva6_pipeline.sv` therefore commits at retirement:
  - the commit is sent when the commit stage retires the instruction (port 0);
  - a scoreboard flush sends one commit with `commit_kill = 1`, which kills
    **every** queued entry not yet committed. If it coincides with a
    retirement, the kill follows one cycle later;
  - a kill also drops a pending `PSYNC`/`PRDC` answer;
  - `PRDC` is queued as already committed: it has no side effects, and its
    result is needed before it can retire.

### 3.3 Memory access
CV-X-IF in CVA6 has no memory interface, so the co-processor has its **own
AXI4 master** (64-bit data, same `ariane_axi` types as CVA6) on the SoC crossbar:
- `corev_apu/src/ariane.sv`: new ports `cop_req_o` / `cop_resp_i`, driven by
  the co-processor and tied to zero in every other configuration.
- `corev_apu/tb/ariane_soc_pkg.sv`: `MlkemCopEn` is derived from the target's
  `CoproType`; `NrSlaves` is 3 when it is set and stays 2 otherwise, so other
  targets and their ID widths are unchanged. Crossbar input 2 is the co-processor.
- `corev_apu/tb/ariane_testharness.sv`: connects `cop_req_o` to `slave[2]`.
- FPGA tops (`ariane_xilinx.sv`, `cva6_altera.sv`) tie the new port off; the
  real connection is made in Phase 9.

LSU transfers: one INCR burst in flight, 64-bit beats, at most 16 beats per
burst, split at 4 KiB boundaries. Addresses must be 8-byte aligned (every
ML-KEM buffer offset is a multiple of 32 bytes).

Coherency with the CVA6 data cache (write-through HPDcache, 16-byte lines) is
done by the driver, `sw/apps/mlkem_cop.h`:
- `cop_publish()`, before the co-processor reads data the CPU wrote: one
  `cbo.clean` and a `fence`. The HPDcache runs a cache operation only after its
  write buffer has drained, so one line is enough for all earlier stores.
- `cop_acquire()`, after `PSYNC` and before the CPU reads co-processor output:
  `cbo.inval` on each line of the buffer. `PSYNC` returns only after every B
  response of the co-processor's writes.
- `cop_fence()`: `fence.i`, flushes and invalidates the whole D-cache. Simple
  but slow; used by the unit tests.
- Target settings: `DcacheFlushOnFence = 0`, `DcacheFlushOnFenceI = 1`,
  `DcacheInvalidateOnFlush = 1`.

## 4. Instruction set

Opcode **custom-0 (0x0B)**, R-type. `funct7` selects the operation.
Other custom opcodes stay free for later extensions.

- `rs1` = memory address (byte address, 64-bit) where the operation has one.
- `rs2` = descriptor, packed fields (below). The driver builds it with `li`.
- `rd`  = result, only for `PSYNC`/`PSTAT`.

Descriptor fields in `rs2`:

| Bits | Field | Meaning |
|---|---|---|
| 4:0 | `dst` | destination slot |
| 9:5 | `sa` | source slot A |
| 14:10 | `sb` | source slot B |
| 18:15 | `d` | bit width for pack/compress (1..12) |
| 19 | `acc` | accumulate into `dst` |
| 20 | `cmp` | apply compress (store) / decompress (load) |
| 31:24 | `n0` | byte parameter: nonce, matrix index j, etc. |
| 39:32 | `n1` | byte parameter: matrix index i, eta, Keccak mode |
| 63:40 | `len` | byte length for Keccak absorb/squeeze |

| funct7 | Mnemonic | Operation | Replaces in C |
|---|---|---|---|
| 0x00 | `PSYNC rd` | wait until the queue is empty; `rd` = status | — |
| 0x01 | `PSTAT rd, rs2` | read without waiting; `rs2[1:0]`: status, busy cycles, executed count, or 3 = killed count | — |
| 0x02 | `PLOAD rs1, rs2` | bytes at `rs1` → slot `dst`, ByteDecode_d, optional Decompress_d | `decode` (+`decompress`) |
| 0x03 | `PSTORE rs1, rs2` | slot `sa` → bytes at `rs1`, optional Compress_d, ByteEncode_d | `encode` (+`compress`) |
| 0x04 | `KINIT rs2` | reset Keccak state; mode `n1`: 0 SHA3-256, 1 SHA3-512, 2 SHAKE128, 3 SHAKE256 | `kec_init` |
| 0x05 | `KABSORB rs1, rs2` | absorb `len` bytes from `rs1`, any alignment (may be repeated) | `kec_absorb` |
| 0x06 | `KSQUEEZE rs1, rs2` | finalize on first call, write `len` bytes to `rs1`, any alignment (may be repeated) | `kec_finalize` + `kec_squeeze` |
| 0x07 | `GENA rs1, rs2` | `dst` = SampleNTT(SHAKE128(rho ‖ `n0` ‖ `n1`)), rho at `rs1` | `sample_ntt` |
| 0x08 | `NOISE rs1, rs2` | `dst` = CBD_eta(SHAKE256(sigma ‖ `n0`)), sigma at `rs1`, eta = `n1` | `prf` + `cbd` |
| 0x09 | `NTT rs2` | `dst` = NTT(`dst`) in place | `ntt` |
| 0x0A | `INTT rs2` | `dst` = NTT⁻¹(`dst`), including ×3303 scaling | `invntt` |
| 0x0B | `BASEMUL rs2` | `dst` (+)= `sa` ∘ `sb` (`acc` selects accumulate) | `basemul_acc` |
| 0x0C | `PADD rs2` | `dst` = `sa` + `sb` mod q | `poly_add` |
| 0x0D | `PSUB rs2` | `dst` = `sa` − `sb` mod q | `poly_sub` |
| 0x0E | `PZERO rs2` | `dst` = 0 | `memset` |
| 0x10 | `PWRC rs1, rs2` | debug: coefficient `n0` of slot `dst` = `rs1[11:0]` | — |
| 0x11 | `PRDC rd, rs2` | debug: `rd` = coefficient `n0` of slot `sa`; waits for the queue like `PSYNC` | — |

All arithmetic is in normal form mod q = 3329, so slot contents match the C
`poly` arrays exactly. This keeps per-instruction checks against C trivial.
`PLOAD` with d = 12 does not reduce, matching `decode(…, 12)`. If it reads a
value >= q it sets status bit 2 (range), which the next `PSYNC` reports and
clears. Encaps uses this for the FIPS 203 modulus check of ek.

The constant-time ciphertext compare and the implicit-rejection select in
Decaps stay in C (1088 bytes, negligible time).

## 5. Poly memory

- 32 slots × 256 coefficients × 12 bits = 96 Kib (12 KB). Since Phase 10 the
  unit of access is a **row**: a vector of eight coefficients (96 bits), so a
  slot is 32 rows and coefficient c sits in row c/8, lane c%8.
- Two banks; row r is in bank parity(r) at bank address {slot, r[4:1]}. Rows
  whose indices differ in one bit, which is every pair an NTT step reads, are
  always in different banks. Each bank is a true dual-port 512 × 96 RAM.
- The poly unit drives all four bank ports. Everything else (LSU, samplers,
  PZERO/PWRC/PRDC) shares one side port, which takes any bank port the poly unit
  leaves idle in that cycle and tells the requester with a grant signal; this is
  what lets PLOAD/PSTORE/GENA/NOISE run while the poly unit works.
- Slot budget for K=3 (A is generated one entry at a time into a temp slot,
  never stored whole):

| Operation | Live slots |
|---|---|
| KeyGen | ŝ 3, ê 3, t̂ 3, A-temp 1 → 10 |
| Encaps | t̂ 3, ŷ 3, e1 3, e2 1, u 3, v 1, μ 1, A-temp 1 → 16 |
| Decaps (decrypt + re-encrypt) | ŝ 3, u 3, v 1, w 1 + Encaps set → ≤ 24 |

32 slots gives headroom for K=4 (Encaps needs 20). Since Phase 10 the driver
double-buffers the matrix entry (two A slots in turn) and Decrypt's u / s slots,
so GENA or PLOAD of the next one overlaps NTT/BASEMUL of the current one; the
highest slot used is 4K+10 (26 for K=4).

## 6. Units

The table is the original Phase 0 estimate. Measured cycles are in Section 11.

| Unit | Baseline design | Estimated cycles |
|---|---|---|
| Keccak | 1 round/cycle, 1600-bit state, rate/mode from `KINIT`; byte lane interface to LSU and sampler | 24 per permutation |
| Sampler | 12-bit rejection sampler fed by Keccak squeeze (FIFO + back-pressure); CBD for eta 2/3 | Keccak-bound |
| NTT/Poly | 1 butterfly unit, modular multiply with Barrett reduction (DSP), zeta ROM (`Z`, `Z2`, 128 × 12 bit each) | ~2 cycles/butterfly → ~1.8k per NTT |
| Packer | ByteEncode/Decode_d with optional (De)Compress_d, 64-bit AXI beats | ~1 cycle per coefficient |
| LSU | AXI4 master, bursts, 64-bit | memory bound |

Baseline estimate for KeyGen + Encaps + Decaps (K=3): Keccak ~6k, NTT/INTT
~43k, basemul ~9k, rest ~5k → **~65k cycles**, before overlap. NTT then
dominates, which sets the Phase 8 priority (more butterflies, banked memory).
These are estimates to be replaced by simulation numbers.

## 7. Software model

Driver header `sw/apps/mlkem_cop.h` wraps each instruction as an inline-asm
intrinsic (`.insn r 0x0B, 0, funct7, rd, rs1, rs2`). `mlkem_hw.c` keeps the
public API of `mlkem.h`, so the existing `test.c` and `kat_test.c` run
unchanged against hardware.

Encaps (K=3) in instruction form:
```
PLOAD  t̂0..t̂2 ← ek (d=12)
GENA   / BASEMUL  for each (i, j): A-temp = A[j][i]; u_i += A-temp ∘ ŷ_j
NOISE  ŷ0..ŷ2 (eta1), NTT each;  e1_0..e1_2, e2 (eta2)
INTT u_i, PADD u_i += e1_i
BASEMUL v += t̂_j ∘ ŷ_j; INTT v; PADD v += e2
PLOAD  μ ← m (d=1, decompress); PADD v += μ
PSTORE ct ← u_i (compress du), v (compress dv)
PSYNC
```
Note: GENA runs before NOISE in the real flow so the ŷ slots are ready first;
the listing above is grouped for clarity.

## 8. Verification

1. Unit level (Verilator + cocotb): each unit against the matching C function
   on random and edge inputs (all-zero, all q−1, maximum-length absorb,
   rejection-heavy seeds).
2. Instruction level: bare-metal C on CVA6 compares every instruction's result
   with the C reference (`sw/apps/inst_test.c`).
3. System level: NIST KATs through `kat_test.c` on CVA6 + co-processor in
   Verilator, 100/100 required.
4. Negative: invalid ek (modulus check), tampered ct, killed (non-committed)
   instructions, reset during an instruction, `PSYNC` with an empty queue.

## 9. Roadmap

| Phase | Deliverable | Exit criterion |
|---|---|---|
| 0 | This spec, host profile | spec agreed |
| 0b | CVA6 software baseline with `mcycle` | cycles per KeyGen/Encaps/Decaps recorded |
| 1 ✅ | CV-X-IF shell in place of `cvxif_example_coprocessor`: decoder, commit handling, FIFO, executor, `PSYNC`/`PSTAT`, `PZERO`/`PADD` with poly memory | inline-asm test passes in CVA6 Verilator (`mlkem_cv64a6` target) |
| 2 ✅ | LSU + packer, AXI master on `slave[2]` of the corev_apu crossbar, fence-based coherency | `PLOAD`/`PSTORE` all d match C |
| 3 ✅ | Keccak unit, `KINIT`/`KABSORB`/`KSQUEEZE` | SHA3/SHAKE match C |
| 4 ✅ | Sampler: `GENA`, `NOISE` | match `sample_ntt`, `prf`+`cbd` |
| 5 ✅ | NTT/Poly: `NTT`, `INTT`, `BASEMUL`, `PSUB` | match C |
| 6 ✅ | `mlkem_hw.c` | 100/100 KAT |
| 7 ✅ | Per-line coherency (`cbo.clean`/`cbo.inval`) instead of full-cache fences; commit from the CVA6 commit stage; interrupt optional | KAT with interrupts on, fewer cache misses |
| 8 ✅ | Performance: banked poly memory, faster NTT/poly unit and sampler. Keccak/NTT overlap via slot-busy flags is **not implemented** | all tests and KATs pass, cycles recorded (no cycle target was set) |
| 9 (in progress) | Synthesis on the lab server (Vivado; Genus for UMC 65 nm) | area, Fmax, power |
| 10 ✅ | Vector architecture (after VPQC, TCSI 2020): eight butterfly lanes with gather/scatter networks, 8-coefficient row memory, row-wide PLOAD/PSTORE and samplers, two instructions at a time (memory-side unit and poly unit), Keccak 2 rounds/cycle | all tests and KATs pass, cycles and place-and-route results recorded |

## 10. Open items

- Target FPGA part and clock goal (lab U250 assumed for synthesis).
- Whether the final system needs K=2/4 at run time or only K=3.
- Ordering of GENA vs. software-visible hash calls when Keccak is shared:
  in the in-order executor this is safe by construction; revisit if overlap is added.
- Keccak/NTT overlap: optional, needs slot-busy tracking in the executor.

## 11. Status and how to run

Phase 1 is done (2026-12-09). `sw/apps/phase1_test.c` passes on CVA6 +
co-processor in Verilator: PWRC/PRDC round trip, PADD, PSUB, PZERO, in-place
operation and a queued chain all match the C formulas (0 mismatches).
One PADD takes 256 co-processor cycles and 263 CPU cycles including PSYNC.

Phase 2 is done (2026-12-10). `sw/apps/phase2_test.c` passes: PLOAD for
d = 1, 4, 5, 10, 11, 12 (raw and with Decompress_d), PSTORE for d = 12 raw and
d = 1, 4, 5, 10, 11 with Compress_d, transfers across a 4 KiB boundary, output
buffers already in the D-cache, and a K = 3 ek round trip, all byte-exact
against the C reference. One 384-byte PLOAD or PSTORE takes about 133
co-processor cycles.

Integration into CVA6:
- `core/include/config_pkg.sv`: new `CoproType` value `COPRO_MLKEM`.
- `corev_apu/src/ariane.sv`: `gen_COPRO_MLKEM` instantiates `mlkem_cop`;
  new AXI master ports `cop_req_o` / `cop_resp_i`.
- `corev_apu/tb/ariane_soc_pkg.sv`, `corev_apu/tb/ariane_testharness.sv`:
  third crossbar input for the co-processor (only for this target).
- `corev_apu/fpga/src/ariane_xilinx.sv`, `corev_apu/altera/src/cva6_altera.sv`:
  new port tied off.
- `core/cva6_pipeline.sv`: commit at retirement and kill on flush (3.2).
- `core/cache_subsystem/cva6_hpicache_if_adapter.sv`: no fetch is forwarded in
  the cycle a flush is forwarded (an assertion fired on `fence.i`).
- `config/target/mlkem_cv64a6/`: copy of `fpga_linux_cv64a6` with
  `CoproType = COPRO_MLKEM`, `FpgaEn = 0`, the fence settings of 3.3,
  `march: rv64imafdc` (GCC 9.2), and a
  `Flist.cva6` that adds the files in `hardware/src`.

Phase 3 is done (2026-12-10). `sw/apps/phase3_test.c` passes: SHA3-256("abc")
against the published digest; SHA3-256, SHA3-512, SHAKE128 and SHAKE256 for 18
input lengths around every rate boundary with inputs and outputs at all byte
alignments (72 cases, guard bytes checked); J-style split absorb (32 + 1088
bytes); SHAKE128 squeezed in four pieces. H(ek) = SHA3-256 over 1184 bytes takes
404 CPU cycles (397 busy) on the co-processor against 383,838 cycles for the C
code on CVA6.

Keccak unit: `hardware/src/mlkem_cop_keccak_core.sv` (1 round/cycle, sponge as
in the C code), `mlkem_cop_keccak.sv` (instruction control), and the byte DMA
engines in `mlkem_cop_dma.sv` (any byte alignment, up to 8 bytes per cycle).
The LSU and the Keccak unit share the AXI master; the executing unit owns it.

Phase 4 is done (2026-12-10). `sw/apps/phase4_test.c` passes: GENA for a 3x3
matrix from an aligned and an unaligned rho, NOISE for eta = 2 and 3 with
nonces 0..5, and KINIT after GENA. GENA takes 241 busy cycles against 137,050
for `sample_ntt` on CVA6; NOISE 164 against 56,132 for `prf` + `cbd`.
Bug found on the way: the sampler's bit buffer kept the bits left over from
the previous GENA/NOISE, and new bytes are ORed above the valid bits, so every
GENA/NOISE after the first was corrupted. The buffer is now cleared when
sampling starts.

Phase 5 is done (2026-12-10). `hardware/src/mlkem_cop_poly.sv` (zeta tables
generated, mod q by multiplication with 82570715 and shift by 38).
`sw/apps/phase5_test.c` passes: NTT of reduced and of unreduced 12-bit inputs,
INTT, INTT(NTT(x)) = x, BASEMUL with and without accumulation, a 3-term inner
product, and INTT(NTT(a) o NTT(b)) against a schoolbook product in
Z_q[X]/(X^256 + 1). NTT 897 busy cycles (C on CVA6: 34,455), INTT 1,025
(40,575), BASEMUL 385 (10,130).
Bug found on the way: the word distance between butterfly halves was 6 bits
wide, so 64 >> 0 became 0 in the first NTT layer and the last INTT layer.

Phase 6 is done (2026-12-10). `sw/lib/mlkem_hw.c` implements the `mlkem.h`
API on the co-processor: each KEM operation queues its whole instruction
stream and waits once; the CPU only builds small inputs, checks H(ek) and does
the constant-time compare/select of Decaps. Unaligned caller buffers are
staged through aligned copies (PLOAD/PSTORE need 8-byte alignment).
- Host check: `sw/lib/cop_emu.c` executes the instruction set in C (using the
  reference functions of mlkem.c), so the unchanged `kat_test.c` and `test.c`
  run against `mlkem_hw.c` on the host: `cd sw/host && make kat` -> 100/100,
  and `test.c` gives the same digests as mlkem.c for K = 2, 3, 4.
- On CVA6: `sw/apps/phase6_kat.c` with the vectors in `sw/apps/kat_vectors.h`
  (generated by `scripts/gen_kat_vectors.py` from the NIST-style files)
  checks KeyGen, Encaps, Decaps and implicit rejection, plus odd-address
  buffers, a pk with a coefficient >= q, and an sk with a wrong H(ek).
  Cycles with whole-cache fences (first vector):

| | CPU cycles | co-processor busy |
|---|---|---|
| KeyGen | 15,768 | 13,982 |
| Encaps | 24,119 | 17,487 |
| Decaps | 34,482 | 24,038 |

Phase 7 is done (2026-12-10), tested together with the Phase 8 hardware.
`sw/apps/phase7_test.c` passes: BASEMUL with acc, KABSORB and in-place NTT
placed after loads that trap (35 instructions killed and offloaded again, each
executed exactly once), and 10/10 KAT vectors with interrupts on (704
interrupts, 2 co-processor instructions killed).
Bug found on the way: the test for which queue entries are in use relied on a
subtraction wrapping at 3 bits inside a wider expression. Verilator extended
the operands first, so after the queue pointer wrapped an entry could miss its
commit and the queue stalled. The distance now has its own 3-bit signal.

Phase 8 is done (2026-12-10) except for Keccak/NTT overlap. All seven tests
pass on one model, including 100/100 KATs. Busy cycles per instruction:

| | Phase 4/5 | Phase 8 | C on CVA6 |
|---|---:|---:|---:|
| NTT | 897 | 449 | 34,268 |
| INTT | 1,025 | 449 | 40,567 |
| BASEMUL | 385 | 193 | 9,821 |
| GENA | 241 | 186 | 136,921 |
| NOISE | 164 | 103 | 56,185 |

PADD went from 256 (Phase 1) to 129.

KEM operations in CPU cycles (co-processor busy cycles in brackets), from
`phase6_kat`. The gain combines per-line coherency (Phase 7), the faster units
and the hardware modulus check (Phase 8); they were not measured separately.

| | Phase 6 | Phase 8 | Speed-up |
|---|---:|---:|---:|
| KeyGen | 15,768 (13,982) | 10,107 (8,798) | 1.56x |
| Encaps | 24,119 (17,487) | 10,553 (9,967) | 2.29x |
| Decaps | 34,482 (24,038) | 16,702 (13,893) | 2.06x |

Phase 9 (in progress, 2026-12-10): out-of-context Vivado 2022.2 runs of the
co-processor alone on the lab server, for xcu250-figd2104-2-e. Flow:
`synth/stage.sh <dir>` collects the sources, `synth/synth.tcl` synthesizes and
places and routes them inside `synth/mlkem_cop_synth_top.sv`, which registers
every port so that interface paths are timed too.

First synthesis, before pipelining (estimate, not placed):

| LUTs | FFs | DSPs | RAMB36 + RAMB18 | Fmax estimate |
|---:|---:|---:|---:|---:|
| 12,617 | 4,454 | 96 | 2 + 2 | about 87 MHz |

Keccak (8,971 LUTs) is the largest unit. The critical path was the poly unit:
memory read, multiply, reduce and write back in one cycle (11.2 ns). Only the
poly unit, PSTORE's Compress and the range check missed 4 ns.

Changes made for timing (not yet measured after place and route):
- `mlkem_cop_poly.sv` is pipelined (read to write 9 cycles, 17 for BASEMUL);
  NTT and BASEMUL share eight `mlkem_cop_mulmod.sv` multipliers (Barrett with
  M = floor(2^28/q), checked for every n < 2^24). Unit testbench passes,
  including operations back to back. Cycles: NTT/INTT 457, BASEMUL 145,
  PADD/PSUB 137.
- `mlkem_cop_lsu.sv`: Compress has a three-stage pipeline (bit buffer 192 bits),
  and the d = 12 range check is registered, so PLOAD finishes one cycle later.

All seven CVA6 tests pass with these changes (2026-12-13), including 100/100
KATs. KEM operations, CPU cycles (co-processor busy cycles in brackets):

| | Phase 8 | Phase 9 RTL |
|---|---:|---:|
| KeyGen | 10,107 (8,798) | 9,900 (8,591) |
| Encaps | 10,553 (9,967) | 10,089 (9,503) |
| Decaps | 16,702 (13,893) | 16,144 (13,335) |

The faster BASEMUL outweighs the slightly slower NTT, PADD and PSTORE.

Still open: place and route results at 250 and 300 MHz, power, the whole
CVA6 + co-processor system, the FPGA top-level connection (`ariane_xilinx.sv`
ties the co-processor's AXI port off), and Genus for UMC 65 nm.

Phase 10 (2026-12-14): vector architecture, modelled on VPQC (Xin et al., IEEE
TCSI 67(8), 2020), then compared with it.

- Poly memory: rows of eight coefficients, two banks by row parity (Section 5).
- Poly unit: eight butterfly lanes, one `mlkem_cop_mulmod` each (the same
  multipliers as before). A gather network forms the lanes' (a, b) pairs from
  two rows and a scatter network writes them back; three layer types
  (len >= 8: pairs in different rows; len 4; len 2). One step per cycle, a
  32-bit row scoreboard stalls a step whose rows still have a write pending.
  INTT folds 128^-1 into its last layer at two cycles per step. BASEMUL is
  Karatsuba (4 products per pair), one row per two cycles. PADD/PSUB one row
  per two cycles.
- LSU: PLOAD/PSTORE move one row per cycle through eight lanes of
  decode/decompress or compress/encode; AXI-bound for d >= 8. PLOAD has an
  unpack and a decompress stage (the single-cycle version missed 250 MHz by
  1.3 ns).
- Samplers: GENA and NOISE write whole rows; NOISE makes eight CBD values per
  cycle. Keccak core: `KecRoundsPerCycle` (package), default 2.
- Executor: two instructions at a time, one on the memory-side unit (LSU or
  Keccak, which share the AXI master) and one on the poly unit, when no slot is
  written by one and used by the other. Simple ops wait for both. The memory's
  side port takes any bank port the poly unit leaves idle (grant signal).
- Driver: two matrix slots in turn (KeyGen, Encrypt), two u / s slot pairs in
  Decrypt, KeyGen stores after the matrix loop.

Unit cycles (unit testbenches): NTT 124, INTT 140, BASEMUL 81, PADD/PSUB 73,
GENA 146, NOISE 77 (159 / 96 with AXI and memory-port stalls).

KEM operations, `kem_bench` (whole system, second of two runs, checked against
mlkem_c), CPU cycles (co-processor busy):

| | K=2 | K=3 | K=4 |
|---|---:|---:|---:|
| KeyGen | 3,225 (2,434) | 5,013 (3,918) | 7,224 (5,803) |
| Encaps | 2,985 (2,598) | 4,548 (4,060) | 6,645 (6,019) |
| Decaps | 5,694 (3,601) | 7,984 (5,378) | 11,091 (7,685) |

VPQC (its Table X, Kyber round 2): Kyber-512 18,556 / 45,886 / 79,989 and
Kyber-1024 39,689 / 81,569 / 136,475 cycles, i.e. 5.5x to 15x more.

Vivado 2022.2, U250, out of context, place and route at 4 ns:

| | Phase 9 | Phase 10, Keccak 1 round | Phase 10, 2 rounds |
|---|---:|---:|---:|
| LUTs | 12,765 | 17,887 | 21,718 |
| FFs | 6,047 | 7,338 | 7,269 |
| DSPs | 22 | 40 | 40 |
| BRAM36 tiles | 4 | 8 | 8 |
| Fmax | 245.9 MHz | 258.8 MHz | 252.0 MHz |
| Fmax, 3.333 ns run | not run | 286.0 MHz | 265.5 MHz |
| Dynamic power at 4 ns (vectorless) | 0.455 W | 0.784 W | 1.811 W |

At 3.333 ns the critical path is the poly unit's op register driving the
write enables of the poly memory banks.

Regression on the CVA6 system (2026-12-14, final build): phases 1 to 7 pass,
including the ML-KEM-768 KAT (100 / 100 vectors; vector 0 takes 5,227 /
4,673 / 8,174 CPU cycles for KeyGen / Encaps / Decaps, Phase 9 took 9,900 /
10,089 / 16,144). `kem_bench` passes for K = 2, 3, 4.
The comparison report is `docs/Phase10_vs_VPQC.pdf`.

Whole-system implementation (CVA6 + co-processor, `mlkem_sys_synth_top`, out
of context; flow: `synth/stage_sys.sh <dir>`, then `./go_sys.sh <part>
<period_ns> <name>` on the Vivado machine):

| Run | Result | LUTs | FFs | DSPs | BRAM tiles |
|---|---|---:|---:|---:|---:|
| Artix-7 200T (Nexys Video), 25 MHz | met, +0.020 ns | 78,455 (58.6 %) | 36,975 | 67 | 33 |
| Artix-7 200T, 50 MHz target | 26.9 MHz | 79,634 | 37,017 | 67 | 33 |
| UltraScale+ U250, 66.7 MHz | met, +0.817 ns (70.5 MHz) | 76,617 | 36,969 | 67 | 32 |
| co-processor inside the system | | 21,417 | 6,473 | 40 | 9 |
| co-processor alone, Artix-7 200T | 65.0 MHz | 23,069 | 7,343 | 40 | 9 |

The system path is inside CVA6 (PMP address registers to the instruction-cache
directory RAM, 52 levels). The co-processor's Artix-7 limit is the byte
aligner of the Keccak write stream (15 levels, 7 carry chains). The Kintex-7
325T (Genesys 2) has no Vivado licence on the lab server. Comparison with
published designs: `docs/Phase10_Implementation_vs_Papers.pdf`.

Unit testbenches (seconds instead of tens of minutes on the SoC):
`hardware/tb/run_poly.sh` (poly unit + memory, 200 random cases against C)
and `hardware/tb/run_keccak.sh` (Keccak unit with an AXI memory model that
can stall: SHA3/SHAKE in all modes and lengths, GENA, NOISE).

Run (from `mlkem_cop/`):
```
scripts/run_test.sh phase1_test --build   # rebuild the Verilator model, then run
scripts/run_test.sh phase1_test           # run only
scripts/run_test.sh phase2_test           # PLOAD / PSTORE test
scripts/run_test.sh phase3_test           # Keccak test (~30 min: the C reference is slow on CVA6)
DEFINES="KAT_RUN=2" scripts/run_test.sh phase6_kat   # 2 KAT vectors (~2 min); all 100 ~30 min
scripts/regress.sh                        # every test, 3 at a time (JOBS), one line each
DEFINES="MLKEM_K=2" scripts/run_test.sh kem_bench   # KeyGen/Encaps/Decaps cycles, K = 2, 3 or 4
```
A run passes only if the test prints its own `PASSED` line. The harness line
`*** SUCCESS ***` alone proves nothing: it is also printed for a killed run.
`run_test.sh` launches the Verilator model directly (with cook.py's arguments)
so the harness cycle limit can be raised: `MAX_CYCLES` (default 200 M; the
harness default of 2 M is too small for the Keccak and later tests). Traces go
to /dev/null unless `TRACE=1`. The model simulates about 5 k cycles/s, and UART
output appears only when the run ends.

Console output goes through the testharness mock UART (`sw/apps/uart_print.h`);
`printf` is not usable because the Verilator harness does not serve HTIF
system calls.
