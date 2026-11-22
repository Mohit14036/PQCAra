# Performance optimization of the ML-KEM-768 vector unit

This document records how the `vfu_pqc` functional unit was made faster: where
the cycles were going, which techniques from the hardware literature were
applied to which algorithm, what each one bought in cycles, what it cost in
area, and which configuration is shipped as the default.

Every configuration below was simulated on the real `lane.sv` and checked
byte-for-byte against **all 100 NIST KAT vectors** for KeyGen, Encaps and
Decaps (plus two tampered-ciphertext checks per vector). Every
optimization is a build option that changes latency and area but never the
computed result.

For the unit itself see [`PQC_ARCHITECTURE.md`](PQC_ARCHITECTURE.md); for how
to build and run, see [`README_PQC.md`](README_PQC.md).

---

## 1. Result

| | Original | **Default (shipped)** | Fastest measured (`max_full`) |
|---|--:|--:|--:|
| KeyGen | 20,808 | **9,553** | 7,901 |
| Encaps | 22,090 | **10,449** | 8,398 |
| Decaps | 30,624 | **13,248** | 10,599 |
| **Round trip** | **73,522** | **33,250** | **26,898** |
| Speedup | 1.00× | **2.21×** | 2.73× |
| NIST KAT | 100/100 | **100/100** | 100/100 |
| Logic, LUT-eq (blocks that vary, §6.1) | 475,620 | **436,639** | not completed |
| Flip-flops (same) | 207,049 | **137,277** | not completed |

Cycles are PQC-unit busy cycles on the real lane (`NrLanes = 2`,
`VLEN = 65536`), measured the same way as in `PQC_ARCHITECTURE.md` §9: each
instruction is dispatched and run to completion before the next, so these are
serialized latencies.

The default is not the fastest configuration. It is the one where every
remaining option costs more area than it returns (§6) — and it is both
faster and smaller in logic than the original. The original datapath
is still available with one line of defines (§8).

---

## 2. Method: profile first

The KEM testbench takes a `+prof` plusarg that prints the latency of every
vector instruction. On the original design, one KeyGen + Encaps + Decaps
spends its 73,522 cycles like this (top entries):

| Opcode | Uses | Cycles each | Share |
|---|--:|--:|--:|
| `NTT` | 15 | 1,032 | 21.1% |
| `INVNTT` | 9 | 1,288 | 15.8% |
| `REDUCE` | 27 | 392 | 14.4% |
| `BASEMUL_ACC` | 12 | 716 | 11.7% |
| `SHAKE128_XOF` | 27 | 264 | 9.7% |
| `REJ` | 27 | 217–219 | 8.0% |

Splitting each opcode's latency into **data movement** (`n_in + n_out`
64-bit words through the lane's one-word-per-cycle VRF port) and **compute**
showed three different kinds of bottleneck, which is what decided the
techniques:

- **Compute-bound kernels**: `NTT`, `INVNTT` spend ~900 of ~1,000 cycles in a
  single serial butterfly.
- **Badly scheduled per-coefficient ops**: `REDUCE` gathers 64 words, computes
  for 256 cycles, then scatters 64 words — for an operation that needs nothing
  but the coefficient in front of it.
- **Serial walks over bit-rearrangements**: `FROMBYTES`/`TOBYTES` take 731
  cycles to move bits between fixed positions.

---

## 3. Techniques, and where they come from

| Technique | Source in the literature | Applied to | Knob |
|---|---|---|---|
| **Parallel butterfly units** — several butterflies of one NTT layer per cycle; they touch disjoint coefficient pairs | Kyber NTT accelerators that scale the number of butterfly units (reported designs with 4, 16 and 64) [1]; memory-parallel iterative NTT [2] | `NTT`, `INVNTT` (and `POLYMUL`, which contains both) | `PQC_NTT_BF` |
| **Streaming / dataflow pipelining** — overlap operand read, compute and write-back instead of gather → compute → scatter | Fully pipelined and multi-path-delay-commutator NTT/arithmetic datapaths [1]; running SHA-3, sampling and NTT in overlapped, pipelined form [3] | `REDUCE`, `TOMONT`, `PADD`, `PSUB` | `PQC_STREAM` |
| **Keccak round unrolling** — several rounds per cycle | One-, two- and three-rounds-per-cycle Keccak datapaths and their latency/area trade-off [4]; cascaded Keccak cores lengthen the critical path [5]; SHA-3/SHAKE is up to ~35% of a lattice KEM's area [6] | all SHA-3/SHAKE ops, `KECCAKPERM` | `PQC_KECCAK_R` |
| **Replication + operation fusion** — evaluate the K=3 basemul pairs together and reduce in the same cycle | Configurable butterflies shared between NTT and point-wise multiplication, pipelined Montgomery reduction [1]; parallel Kyber schedules [3] | `BASEMUL_ACC` | `PQC_BM_G` |
| **Full data parallelism** for combinational per-group functions | High-throughput Kyber designs that keep sampling and packing off the critical schedule [3][7] | `FROMBYTES`, `TOBYTES`, `CBD2`, `FROMMSG` | `PQC_PACK` |
| ″ | ″ | `PVCOMP`, `PVDECOMP`, `PCOMP`, `PDECOMP`, `TOMSG` | `PQC_COMPRESS` |

The technique families were taken from these sources. Only search summaries
and abstracts were consulted, not full texts, so the descriptions above are
limited to what those summaries state. Their reported figures come from
different platforms (FPGA, 40 nm ASIC, Cortex-M, RISC-V cores) and are **not**
directly comparable to the cycle counts here. The closest prior work in
shape — custom Kyber vector instructions on a RISC-V SIMD processor — is [8].

### What each knob does to the RTL

- **`PQC_NTT_BF`** (`ntt_fwd.v`, `ntt_inv.v`). Butterflies are addressed by a
  flat index `b = 0..127` within a layer rather than the reference
  `(start, j)` loop nest, so `NBF` butterflies in one cycle may span several
  blocks in the late layers. For layer `l`: `block = b / L`,
  `j = block·2L + (b mod L)`, zeta index `2^l + block` (forward) or
  `(128 >> l) − 1 − block` (inverse). This visits exactly the reference's
  `(j, k)` pairs. The inverse transform's final ×f scaling also runs `NBF`
  coefficients per cycle.
- **`PQC_STREAM`** (`vfu_pqc.sv`). A new `STREAM` state accepts one operand
  word, transforms its four 16-bit coefficients and writes the result **in
  the same cycle**. `REDUCE` reuses the four `barrett` cores already present
  for `VPQC_BARRETT`; `TOMONT` adds four Montgomery multipliers; `PADD`/`PSUB`
  are int16 add/subtract. With streaming on, the four whole-polynomial blocks
  those ops used to need are not built at all.
- **`PQC_KECCAK_R`** (`keccak_f1600.v`). The round became a pure function of
  the 1600-bit state, chained `R` times between register updates, so a
  permutation takes `24/R` cycles. Applies to all seven Keccak cores in the
  unit.
- **`PQC_BM_G`** (`polyvec_basemul_acc.v`). The original serial datapath is
  kept as `polyvec_basemul_acc_serial`; `polyvec_basemul_acc_par` evaluates
  `G` coefficient groups per cycle with all three polynomial pairs at once and
  the Barrett reduction fused in. This is exact because the reference
  accumulates in `int16`, and `int16` addition wraps the same whether three
  terms are added in sequence or in one expression.
- **`PQC_PACK`, `PQC_COMPRESS`** (nine packing/sampling blocks). Each original
  block is kept as `<name>_serial`; `<name>_par` applies the **same per-group
  function** to every group in one cycle. Reusing the identical function is
  what makes the parallel form bit-exact by construction.
- **`rej_uniform` is unchanged.** Rejection sampling must keep accepted values
  in order, so widening it means a larger order-preserving prefix-sum
  compaction network, and its compute is only ~47 of its ~218 cycles — the
  rest is data movement.

---

## 4. Every algorithm: before and after

Latency per instruction, in cycles, over one KeyGen + Encaps + Decaps.

| Opcode | Uses / round trip | Technique | Knob | Original | Default | Fastest (`max_full`) | Speedup, default | Speedup, fastest |
|---|--:|---|---|--:|--:|--:|--:|--:|
| `NTT` | 15 | parallel butterflies | `PQC_NTT_BF` | 1,032 | 192 | 150 | 5.38× | 6.88× |
| `INVNTT` | 9 | parallel butterflies | `PQC_NTT_BF` | 1,288 | 208 | 154 | 6.19× | 8.36× |
| `REDUCE` | 27 | streaming | `PQC_STREAM` | 392 | 69 | 69 | 5.68× | 5.68× |
| `BASEMUL_ACC` | 12 | K-parallel, fused reduction | `PQC_BM_G` | 716 | 329 | 269 | 2.18× | 2.66× |
| `SHAKE128_XOF` | 27 | round unrolling | `PQC_KECCAK_R` | 264 | 264 | 164 | 1.00× | 1.61× |
| `REJ` | 27 | — (order-preserving; movement-bound) | — | 217–219 | 217–219 | 217–219 | 1.00× | 1.00× |
| `CBD2` | 20 | full parallelism | `PQC_PACK` | 120 | 87 | 87 | 1.38× | 1.38× |
| `FROMBYTES` | 3 | full parallelism | `PQC_PACK` | 731 | 343 | 343 | 2.13× | 2.13× |
| `PADD` | 13 | streaming | `PQC_STREAM` | 138 | 70 | 70 | 1.97× | 1.97× |
| `TOBYTES` | 2 | full parallelism | `PQC_PACK` | 731 | 343 | 343 | 2.13× | 2.13× |
| `SHAKE256_PRF` | 20 | round unrolling | `PQC_KECCAK_R` | 59 | 59 | 39 | 1.00× | 1.51× |
| `TOMONT` | 3 | streaming | `PQC_STREAM` | 392 | 69 | 69 | 5.68× | 5.68× |
| `PVCOMP` | 2 | full parallelism | `PQC_COMPRESS` | 515 | 515 | 319 | 1.00× | 1.61× |
| `SHA3_256_PK` | 2 | round unrolling | `PQC_KECCAK_R` | 422 | 422 | 242 | 1.00× | 1.74× |
| `PVDECOMP` | 1 | full parallelism | `PQC_COMPRESS` | 515 | 515 | 319 | 1.00× | 1.61× |
| `SHAKE256_RK` | 1 | round unrolling | `PQC_KECCAK_R` | 414 | 414 | 234 | 1.00× | 1.77× |
| `PCOMP` | 2 | full parallelism | `PQC_COMPRESS` | 120 | 120 | 87 | 1.00× | 1.38× |
| `FROMMSG` | 2 | full parallelism | `PQC_PACK` | 108 | 75 | 75 | 1.44× | 1.44× |
| `PDECOMP` | 1 | full parallelism | `PQC_COMPRESS` | 216 | 216 | 87 | 1.00× | 2.48× |
| `CTVERIFY` | 1 | — (already one cycle) | — | 147 | 147 | 147 | 1.00× | 1.00× |
| `PSUB` | 1 | streaming | `PQC_STREAM` | 138 | 70 | 70 | 1.97× | 1.97× |
| `SHA3_512_64` | 2 | round unrolling | `PQC_KECCAK_R` | 54 | 54 | 34 | 1.00× | 1.59× |
| `TOMSG` | 1 | full parallelism | `PQC_COMPRESS` | 108 | 108 | 75 | 1.00× | 1.44× |
| `SHA3_512_33` | 1 | round unrolling | `PQC_KECCAK_R` | 51 | 51 | 31 | 1.00× | 1.65× |
| `CMOV` | 1 | — (already one cycle) | — | 19 | 19 | 19 | 1.00× | 1.00× |
| **All 196 instructions** | | | | **73,522** | **33,250** | **26,898** | **2.21×** | **2.73×** |

Three opcodes are deliberately left alone: `REJ` (above), and `CTVERIFY` /
`CMOV`, which already finish their compute in one cycle. Their remaining
latency is all data movement. The four opcodes the ML-KEM program does not
use also benefit: `POLYMUL` is built from `ntt_fwd`/`ntt_inv` and
`KECCAKPERM` from `keccak_f1600`; `MONTMUL` and `BARRETT` already process one
element per cycle.

---

## 5. Configuration table

All 25 configurations, each **100/100** on the NIST KAT. "× floor" is the
round trip divided by the data-movement floor of §7.1 (22,239 cycles).
Configurations marked `PACK=1, COMPRESS=1` were measured before the
compression blocks were given their own knob; in them every packing block is
parallel.

| Config | NTT_BF | KECCAK_R | BM_G | STREAM | PACK | COMPRESS | KeyGen | Encaps | Decaps | Round trip | Speedup | × floor | NIST KAT |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|:-:|
| *Original* | | | | | | | | | | | | | |
| original | 1 | 1 | 0 | 0 | 0 | 0 | 20,808 | 22,090 | 30,624 | **73,522** | 1.00× | 3.31 | 100/100 |
| *One technique at a time* | | | | | | | | | | | | | |
| `stream` | 1 | 1 | 0 | 1 | 0 | 0 | 16,728 | 19,489 | 26,663 | **62,880** | 1.17× | 2.83 | 100/100 |
| `pack` | 1 | 1 | 0 | 0 | 1 | 1 | 19,834 | 21,209 | 28,997 | **70,040** | 1.05× | 3.15 | 100/100 |
| `ntt2` | 2 | 1 | 0 | 0 | 0 | 0 | 18,120 | 18,442 | 25,056 | **61,618** | 1.19× | 2.77 | 100/100 |
| `ntt4` | 4 | 1 | 0 | 0 | 0 | 0 | 16,776 | 16,618 | 22,272 | **55,666** | 1.32× | 2.50 | 100/100 |
| `ntt8` | 8 | 1 | 0 | 0 | 0 | 0 | 16,104 | 15,706 | 20,880 | **52,690** | 1.40× | 2.37 | 100/100 |
| `ntt16` | 16 | 1 | 0 | 0 | 0 | 0 | 15,768 | 15,250 | 20,184 | **51,202** | 1.44× | 2.30 | 100/100 |
| `ntt32` | 32 | 1 | 0 | 0 | 0 | 0 | 15,600 | 15,022 | 19,836 | **50,458** | 1.46× | 2.27 | 100/100 |
| `kec2` | 1 | 2 | 0 | 0 | 0 | 0 | 20,076 | 21,346 | 29,880 | **71,302** | 1.03× | 3.21 | 100/100 |
| `kec3` | 1 | 3 | 0 | 0 | 0 | 0 | 19,832 | 21,098 | 29,632 | **70,562** | 1.04× | 3.17 | 100/100 |
| `kec4` | 1 | 4 | 0 | 0 | 0 | 0 | 19,710 | 20,974 | 29,508 | **70,192** | 1.05× | 3.16 | 100/100 |
| `kec6` | 1 | 6 | 0 | 0 | 0 | 0 | 19,588 | 20,850 | 29,384 | **69,822** | 1.05× | 3.14 | 100/100 |
| `bm1` | 1 | 1 | 1 | 0 | 0 | 0 | 19,647 | 20,542 | 28,689 | **68,878** | 1.07× | 3.10 | 100/100 |
| `bm2` | 1 | 1 | 2 | 0 | 0 | 0 | 19,551 | 20,414 | 28,529 | **68,494** | 1.07× | 3.08 | 100/100 |
| `bm4` | 1 | 1 | 4 | 0 | 0 | 0 | 19,503 | 20,350 | 28,449 | **68,302** | 1.08× | 3.07 | 100/100 |
| `bm8` | 1 | 1 | 8 | 0 | 0 | 0 | 19,479 | 20,318 | 28,409 | **68,206** | 1.08× | 3.07 | 100/100 |
| *Combined* | | | | | | | | | | | | | |
| `balanced` | 4 | 2 | 1 | 1 | 0 | 0 | 10,803 | 11,725 | 15,632 | **38,160** | 1.93× | 1.72 | 100/100 |
| `perf` | 16 | 4 | 4 | 1 | 0 | 0 | 9,285 | 9,793 | 12,932 | **32,010** | 2.30× | 1.44 | 100/100 |
| `max` | 64 | 6 | 16 | 1 | 0 | 0 | 8,875 | 9,279 | 12,226 | **30,380** | 2.42× | 1.37 | 100/100 |
| `balanced_full` | 4 | 2 | 1 | 1 | 1 | 1 | 9,829 | 10,844 | 14,005 | **34,678** | 2.12× | 1.56 | 100/100 |
| `efficient8` | 8 | 1 | 1 | 1 | 1 | 1 | 9,889 | 10,676 | 13,357 | **33,922** | 2.17× | 1.53 | 100/100 |
| `efficient16` | 16 | 1 | 1 | 1 | 1 | 1 | 9,553 | 10,220 | 12,661 | **32,434** | 2.27× | 1.46 | 100/100 |
| `perf_full` | 16 | 4 | 4 | 1 | 1 | 1 | 8,311 | 8,912 | 11,305 | **28,528** | 2.58× | 1.28 | 100/100 |
| `max_full` | 64 | 6 | 16 | 1 | 1 | 1 | 7,901 | 8,398 | 10,599 | **26,898** | 2.73× | 1.21 | 100/100 |
| *Shipped default* | | | | | | | | | | | | | |
| **default** | 16 | 1 | 1 | 1 | 1 | 0 | 9,553 | 10,449 | 13,248 | **33,250** | 2.21× | 1.50 | 100/100 |

Two things stand out:

- **Single techniques look weak; together they compound.** Alone, each buys
  1.03–1.46×. Combined, they reach 2.21–2.73×. Removing one bottleneck exposes
  the next (Amdahl's law), so per-knob rows undersell the result.
- **NTT parallelism saturates early.** 16 → 32 butterflies saves only 744
  cycles, because once the NTT compute is ~130 cycles, its 128 words of data
  movement dominate.

---

## 6. Area and critical path

Each block was synthesized on its own for a Lattice ECP5 with Yosys
(`synth_ecp5`). **LUT-eq** is `LUT4 + 2 × CCU2C` (a carry cell occupies two
LUT positions). **Depth** is the number of mapped cells on the longest
flip-flop-to-flip-flop path — a first-order proxy for the critical path that
is comparable between configurations of one block, not a timing result.

| Block | Knob | Value | LUT-eq | FF | DSP | Depth | LUT-eq vs. original |
|---|---|--:|--:|--:|--:|--:|--:|
| `ntt_fwd` | `PQC_NTT_BF` | 1 | 18,979 | 8,207 | 3 | 45 | 1.00× |
| `ntt_fwd` | `PQC_NTT_BF` | 2 | 22,253 | 8,206 | 6 | 45 | 1.17× |
| `ntt_fwd` | `PQC_NTT_BF` | 4 | 30,331 | 8,205 | 12 | 42 | 1.60× |
| `ntt_fwd` | `PQC_NTT_BF` | 8 | 32,629 | 8,204 | 24 | 42 | 1.72× |
| `ntt_fwd` | `PQC_NTT_BF` | 16 | 39,129 | 8,203 | 48 | 39 | 2.06× |
| `ntt_fwd` | `PQC_NTT_BF` | 32 | 44,249 | 8,202 | 96 | 39 | 2.33× |
| `ntt_fwd` | `PQC_NTT_BF` | 64 | *not completed* | | | | |
| `ntt_inv` | `PQC_NTT_BF` | 1 | 27,494 | 8,217 | 5 | 55 | 1.00× |
| `ntt_inv` | `PQC_NTT_BF` | 4 | 39,489 | 8,213 | 20 | 62 | 1.44× |
| `ntt_inv` | `PQC_NTT_BF` | 16 | 54,253 | 8,209 | 120 | 53 | 1.97× |
| `ntt_inv` | `PQC_NTT_BF` | 64 | *not completed* | | | | |
| `keccak_f1600` | `PQC_KECCAK_R` | 1 | 9,669 | 3,209 | 0 | 7 | 1.00× |
| `keccak_f1600` | `PQC_KECCAK_R` | 2 | 11,484 | 3,209 | 0 | 13 | 1.19× |
| `keccak_f1600` | `PQC_KECCAK_R` | 3 | 19,001 | 3,209 | 0 | 20 | 1.97× |
| `keccak_f1600` | `PQC_KECCAK_R` | 4 | 30,913 | 3,208 | 0 | 27 | 3.20× |
| `keccak_f1600` | `PQC_KECCAK_R` | 6 | 59,771 | 3,209 | 0 | 40 | 6.18× |
| `polyvec_basemul_acc` | `PQC_BM_G` | 0 | 41,246 | 16,408 | 31 | 50 | 1.00× |
| `polyvec_basemul_acc` | `PQC_BM_G` | 1 | 31,645 | 4,107 | 98 | 69 | 0.77× |
| `polyvec_basemul_acc` | `PQC_BM_G` | 2 | 59,645 | 4,107 | 196 | 71 | 1.45× |
| `polyvec_basemul_acc` | `PQC_BM_G` | 4 | 69,308 | 4,106 | 392 | 71 | 1.68× |
| `polyvec_basemul_acc` | `PQC_BM_G` | 8 | 71,202 | 4,105 | 784 | 68 | 1.73× |
| `polyvec_basemul_acc` | `PQC_BM_G` | 16 | *not completed* | | | | |
| `polyvec_tobytes` | `PQC_PACK` | 0 | 55,830 | 21,774 | 2 | 21 | 1.00× |
| `polyvec_tobytes` | `PQC_PACK` | 1 | 18,434 | 9,217 | 0 | 7 | 0.33× |
| `polyvec_frombytes` | `PQC_PACK` | 0 | 44,156 | 21,518 | 2 | 23 | 1.00× |
| `polyvec_frombytes` | `PQC_PACK` | 1 | 2 | 9,217 | 0 | 1 | <0.01× |
| `poly_cbd_eta2` | `PQC_PACK` | 0 | 12,656 | 8,228 | 0 | 17 | 1.00× |
| `poly_cbd_eta2` | `PQC_PACK` | 1 | 770 | 769 | 0 | 1 | 0.06× |
| `poly_frommsg` | `PQC_PACK` | 0 | 387 | 777 | 0 | 9 | 1.00× |
| `poly_frommsg` | `PQC_PACK` | 1 | 2 | 257 | 0 | 1 | 0.01× |
| `polyvec_compress` | `PQC_COMPRESS` | 0 | 53,127 | 19,469 | 22 | 42 | 1.00× |
| `polyvec_compress` | `PQC_COMPRESS` | 1 | 116,481 | 7,681 | 3,647 | 28 | 2.19× |
| `polyvec_decompress` | `PQC_COMPRESS` | 0 | 60,338 | 21,005 | 6 | 32 | 1.00× |
| `polyvec_decompress` | `PQC_COMPRESS` | 1 | 10,754 | 9,985 | 768 | 8 | 0.18× |
| `poly_compress` | `PQC_COMPRESS` | 0 | 8,517 | 6,153 | 16 | 29 | 1.00× |
| `poly_compress` | `PQC_COMPRESS` | 1 | 15,618 | 1,025 | 512 | 19 | 1.83× |
| `poly_decompress` | `PQC_COMPRESS` | 0 | 2,713 | 7,179 | 2 | 21 | 1.00× |
| `poly_decompress` | `PQC_COMPRESS` | 1 | 3,586 | 3,073 | 256 | 8 | 1.32× |
| `poly_tomsg` | `PQC_COMPRESS` | 0 | 6,644 | 4,617 | 16 | 22 | 1.00× |
| `poly_tomsg` | `PQC_COMPRESS` | 1 | 5,382 | 257 | 427 | 13 | 0.81× |
| `poly_barrett_pass` | removed by `PQC_STREAM=1` | — | 10,653 | 8,205 | 2 | 28 | |
| `poly_tomont` | removed by `PQC_STREAM=1` | — | 10,522 | 8,205 | 3 | 33 | |
| `poly_add` | removed by `PQC_STREAM=1` | — | 4,101 | 4,100 | 0 | 8 | |
| `poly_sub` | removed by `PQC_STREAM=1` | — | 4,101 | 4,100 | 0 | 8 | |

### 6.1 Whole unit

The area that changes with the configuration is the sum of the blocks above
times their instance count in `vfu_pqc`: 2 × `ntt_fwd` and 2 × `ntt_inv`
(the unit's own pair plus the pair inside `POLYMUL`), 7 × `keccak_f1600`
(six sponges plus `KECCAKPERM`), and one of each other block. Logic that is
identical in every configuration — operand buffers, sponge wrappers,
`rej_uniform`, `POLYMUL`'s basemul, glue — is excluded.

| Configuration | Round trip | LUT-eq | FF | DSP | LUT-eq vs. original | Area × cycles vs. original |
|---|--:|--:|--:|--:|--:|--:|
| original | 73,522 | 475,620 | 207,049 | 118 | 1.00× | 1.00× |
| `stream` only | 62,880 | 446,243 | 182,439 | 125 | 0.94× | 0.80× |
| **default** | 33,250 | 436,639 | 137,277 | 508 | 0.92× | 0.42× |
| default + `COMPRESS=1` (`efficient16`) | 32,434 | 457,121 | 100,875 | 6,056 | 0.96× | 0.42× |
| `balanced_full` | 34,678 | 422,702 | 100,887 | 5,784 | 0.89× | 0.42× |
| `perf_full` | 28,528 | 643,492 | 100,867 | 6,350 | 1.35× | 0.52× |
| `max_full` | 26,898 | *pending: `nttf_64`, `ntti_64`, `bm_16`* | | | | |

*Area × cycles* is a rough efficiency figure (lower is better); it ignores
clock frequency, which differs between configurations (§6, depth).

The default is **2.21× faster and smaller in logic (−8% LUT-eq) and
registers (−34% flip-flops)** than the original; it pays in hardware
multipliers (508 vs. 118): two-thirds of them (336) are the 16 butterflies
in each of the four NTT blocks and most of the rest (98) the parallel
basemul. That is fine for an ASIC but more than a mid-size FPGA
offers (an ECP5-85F has 156), so on such a device `PQC_NTT_BF=4` is the
better setting. `perf_full` shows what Keccak unrolling costs: 14% fewer
cycles than the default for 47% more LUT-eq.

### 6.2 What the area data says

1. **The serial blocks were not the small ones.** `polyvec_tobytes` serial is
   55,830 LUT-eq; parallel is 18,434 and finishes in one cycle.
   `polyvec_frombytes` drops from 44,156 to 2, `poly_cbd_eta2` from 12,656 to
   770, and `BM_G=1` basemul is smaller than the serial one in LUTs (−23%) and
   flip-flops (−75%). A serial walk needs a dynamically indexed copy of its
   operands, and a 256-entry × 16-bit register file with a variable index
   costs far more in multiplexers than the arithmetic it was meant to save.
   On a target that builds registers from flip-flops rather than SRAM, the
   serial idiom is the expensive one.
2. **Width is cheap; depth is not.** 16 NTT butterflies cost 16× the
   multipliers but only 2.06× the LUT-eq, the same flip-flops, and a slightly
   *shorter* longest path (45 → 39): parallel butterflies are independent
   copies of the same path. Keccak unrolling chains rounds instead, so its
   depth grows linearly — 7, 13, 20, 27, 40 levels for R = 1, 2, 3, 4, 6 —
   while buying at most 5% in cycles, because the Keccak ops are
   movement-bound. If the clock has to slow to match a 4× deeper path,
   unrolling makes wall-clock time *worse*. Across seven cores, R=4 also adds
   ~148k LUT-eq. **That is why the default keeps R=1.**
3. **Constant multiplies explode when replicated.** The compression blocks
   divide by q through a multiply by a constant (`× 1,290,167` in
   `compress10`). Fully parallel, Yosys maps every copy onto hardware
   multipliers: 3,647 DSPs for `polyvec_compress` alone, against 156 on an
   ECP5-85F. For ~816 cycles (2.5%) that is not worth it, so
   **`PQC_COMPRESS` defaults to 0**. `polyvec_decompress` is the exception
   worth revisiting: its multiplier is 3329 (four set bits), so a shift-add
   form would be cheap where the DSP mapping is not.
4. **Streaming is faster and smaller.** It removes four whole-polynomial
   blocks (~29,400 LUT-eq, ~24,600 FF) and adds four Montgomery multipliers.

### 6.3 Why this default

| Knob | Default | Reason |
|---|--:|---|
| `PQC_STREAM` | 1 | faster and smaller |
| `PQC_PACK` | 1 | faster and smaller |
| `PQC_BM_G` | 1 | 2.2× faster basemul with fewer LUTs and FFs than serial (costs 67 DSPs) |
| `PQC_NTT_BF` | 16 | 5.4–6.2× faster NTTs for ~2× LUT-eq, flat critical path; 32 adds <2% |
| `PQC_KECCAK_R` | 1 | ≤5% fewer cycles for 2–6× area and 2–6× path depth, times seven cores |
| `PQC_COMPRESS` | 0 | 2.5% fewer cycles for thousands of DSPs |

---

## 7. What limits further speedup

### 7.1 The data-movement floor

Every instruction has to move `n_in + n_out` 64-bit words through the lane's
one-word-per-cycle VRF port; streaming ops move `n_in` only. Summed over the
program, that is a floor no amount of compute parallelism can beat:

| Stage | Original | Floor | Default | Default ÷ floor |
|---|--:|--:|--:|--:|
| KeyGen | 20,808 | 6,459 | 9,553 | 1.48 |
| Encaps | 22,090 | 6,879 | 10,449 | 1.52 |
| Decaps | 30,624 | 8,901 | 13,248 | 1.49 |
| **Round trip** | **73,522** | **22,239** | **33,250** | **1.50** |

The original ran at 3.3× the floor; the default runs at 1.5×; the fastest
measured configuration at 1.21×. With the current instruction set and VRF
port, **no compute-side change can go below ~22,239 cycles (3.31× the
original)**. Further gains have to cut data movement itself.

### 7.2 Next steps, ranked by measured profile

In the default configuration the largest remaining costs are
`SHAKE128_XOF` (7,128 cycles, 21%) and `REJ` (5,895, 18%). They always run as
a pair, and most of both is the same 105-word XOF output being written to the
VRF by one instruction and read straight back by the next.

1. **Fuse XOF and rejection sampling into one instruction** (scheduling /
   kernel fusion, in the spirit of [3]). Keeping the 840-byte XOF output inside the unit
   removes a 105-word scatter and a 105-word gather per pair: about
   **5,700 cycles (~17%) projected** from the measured per-op latencies. This
   needs a new opcode (`ara_pkg.sv`, `vfu_pqc.sv`) and a program change, so it
   is not done here. The same applies, smaller, to `SHAKE256_PRF` + `CBD2`
   (~640 cycles).
2. **Unroll only the XOF's Keccak core.** One core at R=4 instead of seven
   would save ~2,400 cycles (~7%) for ~21k LUT-eq.
3. **Issue instructions back to back.** All figures here are serialized
   latencies; `PqcInsnQueueDepth = 4` would let dispatch overlap compute.
4. **Widen the VRF path.** Only a wider port or spreading ops over several
   lanes moves the floor itself.

---

## 8. Using and reproducing the configurations

Set options as Verilator/Icarus defines; defaults live in
`hardware/include/pqc_config.vh`.

```bash
# default (recommended) configuration
bash hardware/tb/pqc/run_lane_sim.sh tb_lane_kem_program "+vec=$NIST/kat_vec_0.txt"

# any other configuration; +prof prints the latency of every instruction
PQC_DEFINES="+define+PQC_NTT_BF=32 +define+PQC_KECCAK_R=2" WORK=/tmp/pqc_cfg/mine \
  bash hardware/tb/pqc/run_lane_sim.sh tb_lane_kem_program "+vec=$NIST/kat_vec_0.txt" +prof

# the original, fully serial datapath
PQC_DEFINES="+define+PQC_NTT_BF=1 +define+PQC_KECCAK_R=1 +define+PQC_BM_G=0 \
  +define+PQC_STREAM=0 +define+PQC_PACK=0 +define+PQC_COMPRESS=0" WORK=/tmp/pqc_cfg/orig \
  bash hardware/tb/pqc/run_lane_sim.sh tb_lane_kem_program "+vec=$NIST/kat_vec_0.txt"
```

(`NIST=$PWD/kyber_kem_hardware/kyber_package/vectors/vecs_kemtop_nist`.)

**Cycle table** — build each configuration, check the NIST vectors and print
KeyGen/Encaps/Decaps cycles and speedup:

```bash
bash hardware/tb/pqc/run_config_sweep.sh                 # built-in set, 100 vectors each
bash hardware/tb/pqc/run_config_sweep.sh my_configs.txt 10   # "<name>|<defines>" per line
```

**Area table** — needs Yosys (e.g. OSS CAD Suite):

```bash
bash hardware/tb/pqc/synth_block_area.sh ntt_fwd -DPQC_NTT_BF=16
bash hardware/tb/pqc/synth_block_area.sh keccak_f1600 -DPQC_KECCAK_R=4
```

The full-chip Bender flow picks up `pqc_config.vh` from `hardware/include`;
pass overrides as Bender defines (`--define PQC_NTT_BF=8`).

---

## 9. Verification

- **All 25 configurations: 100/100 NIST KAT** on the real lane, byte-exact
  `pk`, `sk`, `ct`, `ss` for KeyGen/Encaps/Decaps, plus two tampered
  ciphertexts per vector checked against the reference implicit-rejection key.
- **Original behaviour preserved.** With every option at its original value
  the design reproduces 20,808 / 22,090 / 30,624 cycles exactly, re-checked
  after each change.
- **Single-op lane tests** (`tb_lane_vpqc_montmul`, `tb_lane_vpqc_pqc_full`)
  pass under the default, the `perf_full` and the `max_full` configurations.
  `tb_lane_vpqc_pqc_full` now pins its `KECCAKPERM` and `CBD2` reference
  instances to the original one-round-per-cycle and serial datapaths, so an
  optimized build is checked against a different implementation, not a copy
  of itself.
- **Standalone package** (`kyber_kem_hardware/kyber_package`, used by CI):
  28/28 block tests, 24/24 KEM tests, 100/100 NIST KAT.

- **Full-chip Ara** (Bender + Verilator, the new default datapath elaborated
  in): **272/272 `riscv-tests` pass**, no regressions.
- **From a fresh clone**, the CI steps pass: 28/28 block tests, 24/24 KEM
  tests, 100/100 NIST KAT, and the guided demo.

### A bug found on the way

Synthesizing the original `polyvec_basemul_acc` collapsed it to nothing:
`barrett_j` was driven from two `always` blocks (the FSM incremented it; a
second block reset it). Verilator simulates that deterministically and does
not warn, so every test had passed, but the block could not be synthesized
correctly. The reset is now folded into the FSM's own block at the same
cycle, in both `hardware/src/pqc/` and the standalone package; behaviour and
cycle counts are unchanged.

---

## 10. Limits of these numbers

- **No timing closure.** Depth is a proxy. One place-and-route attempt (the
  original forward NTT, ECP5-85F) estimated ~19.7 MHz after placement and did
  not finish routing in 30 minutes; the wide register files are hard to route.
  There is therefore still no clock frequency and no wall-clock latency.
- **Block-level area.** Areas are per block, synthesized alone, for one FPGA
  family. They exclude logic common to all configurations and are not an
  ASIC estimate.
- **Serialized latency.** As in `PQC_ARCHITECTURE.md` §9: no instruction
  overlap, `vle`/`vse` modeled, one lane.
- **`max_full` area is incomplete.** Synthesis of the 64-butterfly NTTs and
  16-group basemul did not finish in the time available.

---

## References

Titles are given where the search results stated them; otherwise the entry
says what the consulted summary attributed to that source.

1. Kyber NTT accelerator literature on FPGA, consulted together: single-butterfly
   designs (324 cycles per n=256 transform on Artix-7), designs with 4, 16 and
   64 butterfly units, pipelined Montgomery reduction, fully pipelined radix-2
   units with conflict-free memory mapping, and multi-path-delay-commutator
   architectures with butterflies shared between NTT, INTT and point-wise
   multiplication —
   https://www.mdpi.com/2079-9292/14/11/2122 ,
   https://www.preprints.org/manuscript/202504.2368 ,
   https://eprint.iacr.org/2023/1038.pdf ,
   https://arxiv.org/pdf/2311.04581
2. *PIP-NTT: Towards a Scalable Memory-Parallelized Accelerator for Iterative
   NTT in PQC* — https://arxiv.org/pdf/2607.18533
3. Electronics (MDPI) article on a high-throughput Kyber schedule running SHA-3,
   sampling and NTT in parallel and pipelined form (877 kOPS reported on
   TSMC 40 nm) — https://www.mdpi.com/2079-9292/14/15/2969
4. IACR ePrint 2026/2139 — one-, two- and three-rounds-per-cycle Keccak
   datapaths and their latency/area trade-off —
   https://eprint.iacr.org/2026/2139.pdf
5. *A High Performance and Efficient Post-Quantum Crypto-Processor for
   FrodoKEM* — https://arxiv.org/pdf/2601.16500
6. *Scabbard: An Exploratory Study on Hardware Aware Design Choices of Learning
   with Rounding-based Key Encapsulation Mechanisms* —
   https://arxiv.org/pdf/2409.09481
7. *Towards ML-KEM & ML-DSA on OpenTitan*, IACR ePrint 2024/1192 —
   https://eprint.iacr.org/2024/1192.pdf
8. *A scalable SIMD RISC-V based processor with customized vector extensions
   for CRYSTALS-kyber*, TU Delft —
   https://repository.tudelft.nl/record/uuid:fce3c05c-fd1d-436c-8404-09291c52b840
