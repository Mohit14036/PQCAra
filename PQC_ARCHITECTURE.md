# ML-KEM-768 on Ara — architecture and execution flow

How the Kyber / ML-KEM-768 (FIPS 203) hardware is built into the Ara RISC-V
vector processor, and what happens cycle by cycle when one of its instructions
executes.

For build and run instructions see [`README_PQC.md`](README_PQC.md). For the
input/output contract and a guided demo, run
`kyber_kem_hardware/kyber_package/scripts/demo_mlkem.py`.

---

## 1. The idea in one paragraph

ML-KEM is built from a small number of heavy, fixed-shape kernels: Keccak
permutations, number-theoretic transforms, modular arithmetic on 256-coefficient
polynomials, and byte (de)serialisation. Rather than bolt on a separate crypto
accelerator with its own memory, this design adds those kernels as a **new
functional unit inside Ara's lane**, reachable through **29 new vector opcodes**
(`VPQC_*`). Operands come from the vector register file, results go back to the
vector register file. ML-KEM then becomes an ordinary straight-line vector
program: KeyGen is 58 vector instructions, Encaps 61, Decaps 77.

The payoff is that the key material never leaves the vector register file
between steps, and the whole scheme reuses Ara's existing operand-fetch,
hazard-tracking and write-back machinery instead of duplicating it.

---

## 2. Scope — read this before anything else

The integration is real from the **vector sequencer** downwards. It is not
plumbed all the way up to instruction fetch.

| Layer | Status |
|---|---|
| `vfu_pqc` functional unit | implemented, simulated |
| Operand queues, operand requester, write-back, hazard/scoreboard wiring | implemented, simulated |
| `ara_sequencer` / `lane_sequencer` dispatch of `VFU_Pqc` | implemented, simulated |
| **RISC-V instruction encoding + `ara_dispatcher.sv` decode** | **not implemented** |

`ara_dispatcher.sv` contains no `VPQC` references. The 29 opcodes exist in
`ara_op_e` and execute when a `pe_req` carrying `vfu = VFU_Pqc` is presented to
the sequencer, but no 32-bit RISC-V instruction word decodes into them. In the
testbenches that `pe_req` is driven directly.

Practical consequence: **you cannot write a C program using these instructions
and run it.** Giving them real encodings (a custom opcode space, intrinsics or
inline asm, plus dispatcher decode) is the next step for anybody wanting to run
this from software.

Also out of scope: the entropy source. The 32-byte seeds `d`, `z`, `m` are
*inputs* to the hardware, exactly as FIPS 203 specifies. A real device supplies
them from a TRNG.

---

## 3. Where the unit sits

`vfu_pqc` is a sibling of the ALU and the multiplier/FPU inside every lane:

```
                    ┌──────────────────── ara.sv ─────────────────────┐
                    │                                                 │
   CVA6 ──────────► │  ara_dispatcher ──► ara_sequencer               │
   (no VPQC decode) │                        │ pe_req (vfu, op,       │
                    │                        │ vs1/vs2/vd, vl)       │
                    │        ┌───────────────┴───────────────┐        │
                    │        ▼                               ▼        │
                    │     lane[0]            ...          lane[N-1]   │
                    └─────────┬───────────────────────────────────────┘
                              │
          ┌───────────────── lane.sv ──────────────────────────────┐
          │                                                       │
          │  lane_sequencer ──► operand_requester ──► VRF banks    │
          │        │                                     │         │
          │        │                                     ▼         │
          │        │                        operand_queues_stage   │
          │        │                        ┌──────────┬────────┐  │
          │        │                        │ AluA/B   │PqcA/B  │  │
          │        │                        └────┬─────┴───┬────┘  │
          │        ▼                             ▼         ▼       │
          │  vector_fus_stage ──►  valu    vmfpu     ►  vfu_pqc    │
          │                          │        │            │       │
          │                          └────────┴────────────┘       │
          │                            result write-back           │
          │                        (back through operand_requester │
          │                             into the VRF banks)        │
          └───────────────────────────────────────────────────────┘
```

### Package-level changes (`hardware/include/ara_pkg.sv`)

| Thing | Before | After |
|---|---|---|
| `NrVFUs` | 7 | 8 — `VFU_Pqc` at index 2 of `vfu_e` |
| `NrOperandQueues` | 9 | 11 — `PqcA`, `PqcB` appended |
| `ara_op_e` | — | + 29 `VPQC_*` opcodes |
| helper | — | `pqc_uses_vs1(op)` — true for the 7 two-operand ops |
| — | — | `PqcInsnQueueDepth = 4` |

`VFU_Pqc` is placed next to `VFU_Alu`/`VFU_MFpu` because, like them, it writes
its results back into the VRF — as opposed to the load/store/slide/mask units,
which are handled differently.

---

## 4. Two operand classes

The 29 opcodes split into three groups, because their arithmetic has
different shapes.

**(a) Elementwise** — `VPQC_MONTMUL`, `VPQC_BARRETT`

Four 16-bit Z_q coefficients are packed into each 64-bit element and processed
one element per cycle, exactly like an ALU op. Four copies of
`montgomery_reduce` / `barrett` run in parallel:

```
 63      48 47      32 31      16 15       0
┌──────────┬──────────┬──────────┬──────────┐   one 64-bit VRF element
│  c3      │  c2      │  c1      │  c0      │   = four Z_q coefficients
└────┬─────┴────┬─────┴────┬─────┴────┬─────┘
     ▼          ▼          ▼          ▼
   [mont]     [mont]     [mont]     [mont]       4 parallel cores
     └──────────┴──────────┴──────────┘
                     ▼  one 64-bit result per cycle
```

**(b) Gather → compute → scatter** — the other 27 opcodes

These kernels are indivisible: Keccak-f1600 needs all 25 state lanes at once, an
NTT needs all 256 coefficients, `polyvec_basemul_acc` needs three whole
polynomials per side. So the unit first **collects** `n_in` consecutive 64-bit
words into an internal buffer, **runs** the primitive once, then **writes out**
`n_out` words.

The internal buffers are `bufA`, `bufB` and `outbuf`, each 12288 bits = **192
words = 3 polynomials**, which is the largest operand any opcode needs.

**(c) Streaming** — `VPQC_REDUCE`, `TOMONT`, `PADD`, `PSUB` (when
`PQC_STREAM=1`, the default)

These are per-coefficient operations on a whole polynomial, so nothing needs to
be collected first. In the `STREAM` state each 64-bit word (four coefficients)
is transformed and written back in the **same cycle** it arrives, overlapping
operand read, compute and write-back. A polynomial takes ~64 cycles instead of
64 + 256 + 64. See [`PQC_OPTIMIZATION.md`](PQC_OPTIMIZATION.md).

---

## 5. Life of one VPQC instruction

Take `VPQC_NTT` (one polynomial in, one polynomial out, `n_in = n_out = 64`).

### Step 1 — dispatch

`ara_sequencer` issues a `pe_req` with `vfu = VFU_Pqc`. `lane_sequencer` checks
`pqc_ready_i` (asserted only when the unit is `IDLE`) and, for `VFU_Pqc`, also
requires both operand-request slots to be free:

```systemverilog
VFU_Pqc : pe_req_ready = !(operand_request_valid_o[PqcA] ||
                           operand_request_valid_o[PqcB]);
```

It then pushes an operand request onto **`PqcA`** for `vs2` (always), and onto
**`PqcB`** for `vs1` — but only when `pqc_uses_vs1(op)`, so single-operand ops
don't stall waiting for a second stream that will never come.

`vl` tells the operand requester how many words to fetch. The caller sets
`vl = n_words * NrLanes`.

### Step 2 — latch the instruction

`vfu_operation_i` is valid for **one cycle only**, so the unit immediately
latches what it needs:

```systemverilog
end else if (state_q == IDLE && vfu_operation_valid_i) begin
  op_q      <= vfu_operation_i.op;
  id_q      <= vfu_operation_i.id;
  vd_base_q <= ara_pkg::vaddr(vfu_operation_i.vd, NrLanes, VLEN);
end
```

`vd_base_q` is computed with `ara_pkg::vaddr()` — the same mapping `valu.sv` and
`operand_requester.sv` use — so scattered words land at the right VRF addresses.
This is why the module must be given the **real** `VLEN`.

### Step 3 — GATHER

The operand queues stream words in. Each cycle both required streams are valid,
one word is accepted:

```systemverilog
wire uses_b       = pqc_uses_vs1(op_q);
wire gather_valid = pqc_operand_valid_i[0] && (!uses_b || pqc_operand_valid_i[1]);

if (state_q == GATHER && gather_valid) begin
  bufA[64*elem_cnt +: 64] <= pqc_operand_i[0];
  if (uses_b) bufB[64*elem_cnt +: 64] <= pqc_operand_i[1];
end
```

Note the operand queues are only 5 entries deep (`DataBufDepth = 5`), far less
than the 192 words a big op may need. That is fine: the FSM drains one word per
cycle and `bufA`/`bufB` *are* the real buffer. The queue just needs to stay
ahead by a word.

GATHER exits when `elem_cnt == n_in - 1`.

### Step 4 — LAUNCH (a deliberate one-cycle bubble)

```systemverilog
// LAUNCH is a one-cycle bubble between GATHER and COMPUTE_WAIT so that the
// last gathered word's non-blocking write has committed before the compute
// block samples its inputs (real race found earlier in simulation).
```

`bufA` is written with `<=`, so on the final GATHER cycle the last word has not
landed yet. Starting the primitive in that same cycle would feed it a stale
buffer. LAUNCH costs one cycle and removes the race. Every primitive's start
pulse is `launch && op_q == <its opcode>`, so exactly one block starts.

### Step 5 — COMPUTE_WAIT

All ~26 primitive blocks are instantiated in parallel and permanently wired to
`bufA`/`bufB`; only the one whose start pulse fired is actually running. Their
`done` and output are muxed by `op_q`:

```systemverilog
case (op_q)
  VPQC_NTT:        begin comp_done = ntt_done;  comp_res[4095:0] = ntt_out;  end
  VPQC_KECCAKPERM: begin comp_done = keccak_done; comp_res[1599:0] = keccak_state_out; end
  ...
```

On `comp_done` the result is captured into `outbuf`. This is a spatial design —
every kernel has its own silicon, nothing is time-multiplexed — which costs area
but keeps each already-verified block untouched.

### Step 6 — SCATTER

One word per granted cycle is written back to the VRF:

```systemverilog
assign pqc_result_addr_o  = vaddr_t'(vd_base_q + {56'd0, elem_cnt});
assign pqc_result_be_o    = 8'hFF;              // full 64-bit words
assign pqc_result_wdata_o = (op_q == VPQC_MONTMUL) ? montmul_word
                          : (op_q == VPQC_BARRETT) ? barrett_word
                          : outbuf[64*elem_cnt +: 64];
```

`elem_cnt` advances only on `pqc_result_gnt_i`, so back-pressure from the VRF
banks is handled naturally. SCATTER exits at `elem_cnt == n_out - 1`.

### Step 7 — DONE

`DONE_ST` raises `pqc_vinsn_done_o` as a one-hot mask on the instruction ID:

```systemverilog
assign pqc_vinsn_done_o = ((state_q == DONE_ST) ||
                           (state_q == EW_RUN && ew_run_complete))
                          ? ({{(NrVInsn-1){1'b0}}, 1'b1} << id_q) : '0;
```

That propagates `lane_sequencer → lane → ara → ara_sequencer`, retiring the
instruction in the scoreboard and releasing any dependent instruction.

### FSM summary

| State | Does | Leaves when |
|---|---|---|
| `IDLE` | asserts `pqc_ready_o`; latches op/id/vd on dispatch | `vfu_operation_valid_i` |
| `EW_RUN` | elementwise: 1 element in, 1 result out per cycle | operands valid **and** write granted |
| `GATHER` | buffers `n_in` words into `bufA`/`bufB` | `elem_cnt == n_in-1` |
| `LAUNCH` | one-cycle bubble; fires the primitive's start pulse | always (1 cycle) |
| `COMPUTE_WAIT` | the selected primitive runs; result → `outbuf` | `comp_done` |
| `SCATTER` | writes `n_out` words to `vd` | `elem_cnt == n_out-1` |
| `STREAM` | streaming ops: 1 word in, transformed, 1 word out per cycle | `elem_cnt == n_in-1` with write granted |
| `DONE_ST` | raises `pqc_vinsn_done_o` | always (1 cycle) |

---

## 6. The write-back path, and one subtlety worth knowing

`vfu_pqc`'s result port joins `operand_requester.sv` as a sixth global master
(`NrGlobalMasters` 5 → 6). Because `PqcA`/`PqcB` and the PQC write port are not
contiguous with the existing queues, the arbiter inputs are concatenated
explicitly rather than taken as a range.

The subtlety: the per-bank request bit **must be cleared every cycle** before
being set for the bank the current word targets.

```systemverilog
ext_operand_req[bank][VFU_Pqc] = 1'b0;     // default-clear, like every other VFU
...
ext_operand_req[pqc_result_addr_i[idx_width(NrBanks)-1:0]][VFU_Pqc] = pqc_result_req_i;
```

Without the default-clear, the bit latches high for every bank the unit has ever
written. Single-word ops look fine, so this is easy to miss — but a SCATTER of
25–192 words cycles through all 8 banks, every stale bank keeps its write-enable
asserted, and each gets overwritten by whatever word is in flight. Multi-word
results come back corrupted.

---

## 7. Opcode reference

`n_in` / `n_out` are 64-bit words. Ops marked ● also read `vs1` into `PqcB`.

| Opcode | n_in | n_out | vs1 | Role in ML-KEM |
|---|---:|---:|:--:|---|
| `VPQC_MONTMUL` | 1/elem | 1/elem | ● | Montgomery multiply, 4×Z_q per element |
| `VPQC_BARRETT` | 1/elem | 1/elem | | Barrett reduce, 4×Z_q per element |
| `VPQC_KECCAKPERM` | 25 | 25 | | raw Keccak-f1600 permutation |
| `VPQC_SHA3_512_33` | 5 | 8 | | G(d‖k) — KeyGen seed expansion → ρ‖σ |
| `VPQC_SHA3_512_64` | 8 | 8 | | G(m‖H(pk)) — Encaps/Decaps |
| `VPQC_SHA3_256_PK` | 148 | 4 | | H(pk) over all 1184 bytes |
| `VPQC_SHAKE128_XOF` | 5 | 105 | | XOF for sampling the matrix Â (840 B) |
| `VPQC_SHAKE256_PRF` | 5 | 16 | | PRF for noise sampling (128 B) |
| `VPQC_SHAKE256_RK` | 140 | 4 | | implicit-rejection key J(z‖ct) |
| `VPQC_REJ` | 105 | 65 | | rejection sampling → 256 coeffs + counter |
| `VPQC_CBD2` | 16 | 64 | | centred binomial noise, η=2 |
| `VPQC_NTT` | 64 | 64 | | forward NTT |
| `VPQC_INVNTT` | 64 | 64 | | inverse NTT |
| `VPQC_REDUCE` | 64 | 64 | | Barrett pass over a polynomial |
| `VPQC_TOMONT` | 64 | 64 | | into Montgomery domain |
| `VPQC_PADD` | 64 | 64 | ● | polynomial add |
| `VPQC_PSUB` | 64 | 64 | ● | polynomial subtract |
| `VPQC_POLYMUL` | 64 | 64 | ● | full polynomial multiply |
| `VPQC_BASEMUL_ACC` | 192 | 64 | ● | 3-element pointwise multiply-accumulate |
| `VPQC_TOBYTES` | 192 | 144 | | serialise polyvec → 1152 B |
| `VPQC_FROMBYTES` | 144 | 192 | | deserialise 1152 B → polyvec |
| `VPQC_PVCOMP` | 192 | 120 | | compress polyvec → 960 B (d_u=10) |
| `VPQC_PVDECOMP` | 120 | 192 | | decompress 960 B → polyvec |
| `VPQC_PCOMP` | 64 | 16 | | compress poly → 128 B (d_v=4) |
| `VPQC_PDECOMP` | 16 | 64 | | decompress 128 B → poly |
| `VPQC_FROMMSG` | 4 | 64 | | 32-byte message → polynomial |
| `VPQC_TOMSG` | 64 | 4 | | polynomial → 32-byte message |
| `VPQC_CTVERIFY` | 136 | 1 | ● | constant-time compare of two 1088-B ct |
| `VPQC_CMOV` | 5 | 4 | ● | constant-time select (FO transform) |

The arithmetic lives in `hardware/src/pqc/*.v` (26 separately verified blocks);
`vfu_pqc` only feeds them and moves their results.

---

## 8. ML-KEM as a vector program

### KeyGen — 58 instructions, `d‖z → pk (1184 B), sk (2400 B)`

```
  SHA3_512_33                    (d‖3)  → ρ‖σ
  9 × { SHAKE128_XOF ; REJ }            → Â, the 3×3 matrix in NTT domain
  6 × { SHAKE256_PRF ; CBD2 }           → s (3 polys), e (3 polys)
  3 × { NTT ; REDUCE ; NTT ; REDUCE }   → ŝ, ê
  3 × { BASEMUL_ACC ; TOMONT ; PADD ; REDUCE }
                                        → t̂ = Âŝ + ê
  TOBYTES ×2                            → sk[0..1151] = ŝ, pk[0..1151] = t̂
  SHA3_256_PK                           → H(pk) into sk[2336..2367]
```
ρ is appended to `pk`, and `z` to `sk`, by plain data movement.

### Encaps — 61 instructions, `pk, m → ct (1088 B), ss (32 B)`

```
  SHA3_256_PK                           → H(pk)
  SHA3_512_64        (m‖H(pk))          → K̄‖r    (K̄ becomes ss)
  prog_indcpa_enc                       → ct      (59 instructions)
```

### Decaps — 77 instructions, `sk, ct → ss (32 B)`

```
  FROMBYTES ; PVDECOMP ; PDECOMP        → ŝ, u, v
  3 × { NTT ; REDUCE }                  → NTT(u)
  BASEMUL_ACC ; INVNTT ; PSUB ; REDUCE  → m' = v − ŝᵀ·NTT(u)
  TOMSG                                 → m'
  SHA3_512_64        (m'‖h)             → K̄'‖r'
  prog_indcpa_enc                       → re-encrypted ct'   (59 instructions)
  CTVERIFY           (ct, ct')          → fail flag
  SHAKE256_RK        (z‖ct)             → rejection key
  CMOV                                  → ss = fail ? rejection key : K̄'
```

Decaps is the most expensive stage precisely because the Fujisaki–Okamoto
transform makes it **re-run the whole encryption** to check the ciphertext:
77 = 18 instructions of decryption + the same 59-instruction `indcpa_enc` block
Encaps uses. `CTVERIFY` and `CMOV` are branchless on purpose — a tampered
ciphertext yields a *different pseudorandom key*, not an error, and takes the
same time.

### The shared IND-CPA encryption block — 59 instructions

```
  FROMBYTES ; FROMMSG
  9 × { SHAKE128_XOF ; REJ }            → Â
  7 × { SHAKE256_PRF ; CBD2 }           → r (3), e1 (3), e2 (1)
  3 × { NTT ; REDUCE }                  → r̂
  3 × BASEMUL_ACC ; BASEMUL_ACC         → Âᵀr̂ and t̂ᵀr̂
  3 × { INVNTT ; PADD ; REDUCE }        → u = INTT(Âᵀr̂) + e1
  INVNTT ; PADD ; PADD ; REDUCE         → v = INTT(t̂ᵀr̂) + e2 + Decompress(m)
  PVCOMP ; PCOMP                        → ct = c1(960 B) ‖ c2(128 B)
```

---

## 9. Measured performance

Real `lane.sv` under Verilator 5.047, `NrLanes = 2`, `VLEN = 65536`, NIST KAT
vector 0. "Original" is the fully serial datapath; "default" is the shipped
configuration in `hardware/include/pqc_config.vh`:

| Stage | Vector instrs | Original cycles | cycles/instr | **Default cycles** | cycles/instr |
|---|---:|---:|---:|---:|---:|
| KeyGen | 58 | 20,808 | 359 | **9,553** | 165 |
| Encaps | 61 | 22,090 | 362 | **10,449** | 171 |
| Decaps | 77 | 30,624 | 398 | **13,248** | 172 |
| **KeyGen + Encaps + Decaps** | **196** | **73,522** | — | **33,250** | — |

How the default was reached — profiling, the parallelism and scheduling
techniques applied to each opcode, 25 measured configurations, and per-block
area — is in [`PQC_OPTIMIZATION.md`](PQC_OPTIMIZATION.md).

On the original datapath, across vectors 0, 1, 2, 7, 42 and 99 the KeyGen figure spans 20,808–20,816 — a
spread of 8 cycles (0.04%). The variation is entirely in `VPQC_REJ`, which needs
a data-dependent number of XOF squeezes to fill Â. Â derives from the **public**
seed ρ, so the only data-dependent timing in the design depends on public data;
the secret-dependent paths are fixed-latency.

### How to read these numbers

They are **latencies, summed with no overlap**. The testbench's `exec` task
dispatches one instruction and waits for `vinsn_done` before issuing the next,
so 73,522 is a conservative upper bound rather than a pipelined-throughput
figure. Specifically:

- `PqcInsnQueueDepth = 4` allows up to four instructions in flight, which would
  hide dispatch overhead. **Not measured.**
- The unit itself is not pipelined — gather→compute→scatter handles one op at a
  time — so unit throughput ≈ 1/latency. The queue depth hides issue cost, not
  compute.
- `vle`/`vse` are **modeled** in the testbench, not run through Ara's real
  load/store unit. 51,344 words move free of charge. A full-system number is
  strictly higher.
- One lane is instantiated. Since each VPQC op is a whole-block operation inside
  a single lane's unit, **do not assume this scales with lane count** — that is
  not measured.
- **Nothing has been synthesised**, so there is no frequency and therefore no
  defensible ops/sec figure.

---

## 10. How the design is verified

| Layer | What it checks | Tool | Result |
|---|---|---|---|
| Primitive blocks | each of the 26 blocks against a reference | Icarus | 28/28 |
| KEM top level | standalone keygen/encaps/decaps/full-loop | Icarus | 24/24 |
| NIST KAT, standalone | 100 vectors, chained three stages | Icarus | 100/100 |
| Lane op tests | single `VPQC_*` ops on the real `lane.sv` | Verilator | pass, bit-exact |
| NIST KAT, real lane | 100 vectors, all three stages as vector programs | Verilator | 100/100 |
| Ara `riscv-tests` | no regression in the base RVV suite | Verilator | 272/272 |

Seven independent reasons the KAT test is not fooling itself:

1. **The reference is independent.** Expected bytes come from `kyber-py`, a
   separate pure-Python FIPS 203 implementation — the RTL is never compared
   against itself.
2. **The inputs are not self-chosen.** `d`, `z`, `m` come from the NIST AES-256
   CTR-DRBG KAT procedure (SP 800-90A, no derivation function), so anyone can
   regenerate identical inputs *and* expected outputs.
3. **There is an explicit vacuous-pass guard.** If the vector file fails to
   parse, the reference bytes stay `x` and the test reports
   `FAIL -- vector file not parsed`. A missing file fails rather than passing.
4. **The round trip closes on hardware, not on the vector file.** Encaps
   consumes the `pk` the lane just produced; Decaps consumes the lane's own `sk`
   and its own `ct`. A KeyGen bug propagates forward and is caught downstream.
5. **Decaps is checked twice** — against the reference *and* against the lane's
   own Encaps shared secret.
6. **A sampling sanity check** confirms every rejection-sampled polynomial
   actually produced 256 coefficients.
7. **A negative control.** Flipping one bit of the expected shared secret makes
   the identical test report `FAIL` — proof the comparison is live.

---

## 11. Known gaps

- **No instruction encoding or dispatcher decode** (§2). This is the big one.
- **No timing closure.** Per-block area and logic depth exist (Yosys, ECP5;
  [`PQC_OPTIMIZATION.md`](PQC_OPTIMIZATION.md) §6), but there is no
  place-and-route timing, power or ASIC data. The blocks that remain serial keep
  dynamically indexed 256-entry register-file copies of their operands, which
  dominate their area and are hard to route; that is the next thing to attack.
- **No masking or reduction support** for `VFU_Pqc` operand requests.
- **Pipelined issue unmeasured** (§9).
- **The two tampered-ciphertext tests both hit the same region.** The generator
  flips bytes 100 and 500, both inside the 960-byte compressed `u` vector, so
  the 128-byte `v` part is never tampered — and the testbench nevertheless
  prints `tampered v-part` for the second one. Implicit rejection does work for
  both cases tested, but coverage is narrower than the output claims. Moving the
  second flip to ~byte 1000 would genuinely widen it.
- **Single-lane results only** (§9).
- **Data movement now dominates.** The default runs at 1.5× the floor set by
  moving every operand through the one-word-per-cycle VRF port; fusing
  `SHAKE128_XOF` with `REJ` is the largest remaining step
  ([`PQC_OPTIMIZATION.md`](PQC_OPTIMIZATION.md) §7).
