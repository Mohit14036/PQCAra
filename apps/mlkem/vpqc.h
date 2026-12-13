// vpqc.h -- issuing ML-KEM (VPQC_*) vector instructions from a C program.
//
// Each VPQC instruction is one 32-bit R-type word in the RISC-V custom-1
// opcode space (0x2b); the Ara dispatcher decodes it:
//   [31:25] funct7 = operation index (the order of the enum below)
//   [24:20] vs2    [19:15] vs1    [14:12] 0    [11:7] vd    [6:0] 0x2b
// The register fields name vector registers. The element count is vl, set
// with vsetvli at SEW = 64: one element is one 64-bit word of the object.
//
// Data layout: the PQC unit sits in every lane and works on a whole object
// inside one lane. Ara spreads element e of a vector over lane (e % NR_LANES),
// so an object is kept in memory "lane-interleaved": word k of the object is
// stored NR_LANES times, at wmem[k*NR_LANES + l] for l = 0..NR_LANES-1. A
// plain vector load then hands every lane the whole object, all lanes run the
// same operation, and a plain vector store writes the result back in the
// same layout, so objects are used by consecutive instructions in place.
// The small helpers below access bytes of such objects from the scalar core.

#ifndef VPQC_H
#define VPQC_H

#include <stdint.h>

#ifndef NR_LANES
#define NR_LANES 2
#endif

// Operation indices; the same order as the VPQC_* entries of ara_op_e.
enum {
  OP_MONTMUL, OP_BARRETT, OP_KECCAKPERM, OP_CBD2, OP_POLYMUL,
  OP_SHA3_512_33, OP_SHA3_512_64, OP_SHA3_256_PK,
  OP_SHAKE128_XOF, OP_SHAKE256_PRF, OP_SHAKE256_RK,
  OP_NTT, OP_INVNTT, OP_REDUCE, OP_TOMONT,
  OP_PADD, OP_PSUB, OP_BASEMUL_ACC, OP_REJ,
  OP_TOBYTES, OP_FROMBYTES, OP_PVCOMP, OP_PVDECOMP,
  OP_PCOMP, OP_PDECOMP, OP_FROMMSG, OP_TOMSG,
  OP_CTVERIFY, OP_CMOV,
  NUM_OPS
};

// Register groups (LMUL = 8): first source v8, second source v16, result v24.
#define VPQC_INSN(idx) \
  asm volatile(".insn r 0x2b, 0, " #idx ", x24, x16, x8" ::: "memory")

static inline void vpqc_issue(int op) {
  switch (op) {
    case OP_CBD2:          VPQC_INSN(3);  break;
    case OP_SHA3_512_33:   VPQC_INSN(5);  break;
    case OP_SHA3_512_64:   VPQC_INSN(6);  break;
    case OP_SHA3_256_PK:   VPQC_INSN(7);  break;
    case OP_SHAKE128_XOF:  VPQC_INSN(8);  break;
    case OP_SHAKE256_PRF:  VPQC_INSN(9);  break;
    case OP_SHAKE256_RK:   VPQC_INSN(10); break;
    case OP_NTT:           VPQC_INSN(11); break;
    case OP_INVNTT:        VPQC_INSN(12); break;
    case OP_REDUCE:        VPQC_INSN(13); break;
    case OP_TOMONT:        VPQC_INSN(14); break;
    case OP_PADD:          VPQC_INSN(15); break;
    case OP_PSUB:          VPQC_INSN(16); break;
    case OP_BASEMUL_ACC:   VPQC_INSN(17); break;
    case OP_REJ:           VPQC_INSN(18); break;
    case OP_TOBYTES:       VPQC_INSN(19); break;
    case OP_FROMBYTES:     VPQC_INSN(20); break;
    case OP_PVCOMP:        VPQC_INSN(21); break;
    case OP_PVDECOMP:      VPQC_INSN(22); break;
    case OP_PCOMP:         VPQC_INSN(23); break;
    case OP_PDECOMP:       VPQC_INSN(24); break;
    case OP_FROMMSG:       VPQC_INSN(25); break;
    case OP_TOMSG:         VPQC_INSN(26); break;
    case OP_CTVERIFY:      VPQC_INSN(27); break;
    case OP_CMOV:          VPQC_INSN(28); break;
    default: break;
  }
}

// Words read (n_in) and written (n_out) by each operation, and whether it
// takes a second source operand. They match the tables in vfu_pqc.sv.
static const uint8_t N_IN[NUM_OPS] = {
  [OP_SHA3_512_33] = 5,   [OP_SHA3_512_64] = 8,   [OP_SHA3_256_PK] = 148,
  [OP_SHAKE128_XOF] = 5,  [OP_SHAKE256_PRF] = 5,  [OP_SHAKE256_RK] = 140,
  [OP_NTT] = 64, [OP_INVNTT] = 64, [OP_REDUCE] = 64, [OP_TOMONT] = 64,
  [OP_PADD] = 64, [OP_PSUB] = 64, [OP_BASEMUL_ACC] = 192, [OP_REJ] = 105,
  [OP_CBD2] = 16,
  [OP_TOBYTES] = 192, [OP_FROMBYTES] = 144, [OP_PVCOMP] = 192, [OP_PVDECOMP] = 120,
  [OP_PCOMP] = 64, [OP_PDECOMP] = 16, [OP_FROMMSG] = 4, [OP_TOMSG] = 64,
  [OP_CTVERIFY] = 136, [OP_CMOV] = 5,
};
static const uint8_t N_OUT[NUM_OPS] = {
  [OP_SHA3_512_33] = 8,   [OP_SHA3_512_64] = 8,   [OP_SHA3_256_PK] = 4,
  [OP_SHAKE128_XOF] = 105, [OP_SHAKE256_PRF] = 16, [OP_SHAKE256_RK] = 4,
  [OP_NTT] = 64, [OP_INVNTT] = 64, [OP_REDUCE] = 64, [OP_TOMONT] = 64,
  [OP_PADD] = 64, [OP_PSUB] = 64, [OP_BASEMUL_ACC] = 64, [OP_REJ] = 65,
  [OP_CBD2] = 64,
  [OP_TOBYTES] = 144, [OP_FROMBYTES] = 192, [OP_PVCOMP] = 120, [OP_PVDECOMP] = 192,
  [OP_PCOMP] = 16, [OP_PDECOMP] = 64, [OP_FROMMSG] = 64, [OP_TOMSG] = 4,
  [OP_CTVERIFY] = 1, [OP_CMOV] = 4,
};
static inline int vpqc_uses_b(int op) {
  return op == OP_PADD || op == OP_PSUB || op == OP_BASEMUL_ACC ||
         op == OP_CTVERIFY || op == OP_CMOV;
}

// Working memory: MEM_BYTES of object space, kept lane-interleaved.
#define MEM_BYTES 131072
static uint64_t wmem[(MEM_BYTES / 8) * NR_LANES] __attribute__((aligned(64)));
static inline uint64_t *wp(int a) { return &wmem[(a >> 3) * NR_LANES]; }

// Write n bytes (any alignment of n; a must be a multiple of 8) into an object.
static inline void l_put(int dst, const uint8_t *src, int n) {
  uint64_t *d = wp(dst);
  for (int k = 0; k < (n >> 3); k++) {
    uint64_t w;
    __builtin_memcpy(&w, src + 8 * k, 8);
    for (int l = 0; l < NR_LANES; l++) d[k * NR_LANES + l] = w;
  }
  if (n & 7) {  // partial last word: keep the bytes beyond n
    int k = n >> 3;
    uint64_t w = d[k * NR_LANES];
    __builtin_memcpy(&w, src + 8 * k, n & 7);
    for (int l = 0; l < NR_LANES; l++) d[k * NR_LANES + l] = w;
  }
}
// Read n bytes of an object (lane 0's copy).
static inline void l_get(uint8_t *dst, int src, int n) {
  const uint64_t *s = wp(src);
  for (int k = 0; k < (n >> 3); k++) __builtin_memcpy(dst + 8 * k, &s[k * NR_LANES], 8);
  if (n & 7) __builtin_memcpy(dst + (n & ~7), &s[(n >> 3) * NR_LANES], n & 7);
}
// Copy n bytes (a multiple of 8) between objects.
static inline void l_copy(int dst, int src, int n) {
  uint64_t *d = wp(dst);
  const uint64_t *s = wp(src);
  for (int k = 0; k < (n >> 3); k++)
    for (int l = 0; l < NR_LANES; l++) d[k * NR_LANES + l] = s[k * NR_LANES];
}
// Set one byte of an object (in every lane).
static inline void l_set8(int a, uint8_t v) {
  uint64_t *d = wp(a & ~7);
  int sh = 8 * (a & 7);
  for (int l = 0; l < NR_LANES; l++) d[l] = (d[l] & ~((uint64_t)0xff << sh)) | ((uint64_t)v << sh);
}
// Clear n bytes (a multiple of 8) of an object.
static inline void l_zero(int dst, int n) {
  uint64_t *d = wp(dst);
  for (int k = 0; k < (n >> 3) * NR_LANES; k++) d[k] = 0;
}

// Optional profile (-DPROFILE): cycles spent in the vector part of each operation.
#ifdef PROFILE
static uint64_t prof_vec[NUM_OPS], prof_n[NUM_OPS];
static inline uint64_t rdcycle(void) { uint64_t c; asm volatile("csrr %0, cycle" : "=r"(c)); return c; }
#define PROF(x) x
#else
#define PROF(x)
#endif

// One ML-KEM step: load the source object(s) into vector registers, run the
// VPQC instruction, and store the result, all in place. Word counts come
// from the tables above.
static inline void vpqc_op(int op, int a, int b, int d) {
  const int nin = N_IN[op], nout = N_OUT[op];
  asm volatile("fence" ::: "memory");  // scalar stores visible to the vector load unit
  PROF(uint64_t c0 = rdcycle();)
  asm volatile("vsetvli zero, %0, e64, m8, ta, ma\n\t"
               "vle64.v v8, (%1)" :: "r"(nin * NR_LANES), "r"(wp(a)) : "memory");
  if (vpqc_uses_b(op)) asm volatile("vle64.v v16, (%0)" :: "r"(wp(b)) : "memory");
  vpqc_issue(op);
  asm volatile("vsetvli zero, %0, e64, m8, ta, ma\n\t"
               "vse64.v v24, (%1)" :: "r"(nout * NR_LANES), "r"(wp(d)) : "memory");
  asm volatile("fence" ::: "memory");  // wait for the vector store before reading it
  PROF(prof_vec[op] += rdcycle() - c0; prof_n[op]++;)
}

#endif  // VPQC_H
