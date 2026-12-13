/* Software interface of the ML-KEM co-processor.
 *
 * Every co-processor instruction is an R-type word in the custom-0 opcode
 * (0x0B) with funct3 = 0 and funct7 = operation. rs1 carries an address or a
 * data value, rs2 a descriptor built with the MLKEM_DESC_* helpers below.
 *
 * Instructions without a result return immediately and run in order on the
 * co-processor. cop_sync() (PSYNC) blocks until all of them have finished, and
 * cop_rdc() (PRDC) waits the same way before returning its coefficient.
 */
#ifndef MLKEM_COP_H
#define MLKEM_COP_H
#include <stdint.h>

/* funct7 values, matching mlkem_cop_pkg::op_e. */
#define COP_PSYNC   0x00
#define COP_PSTAT   0x01
#define COP_PLOAD   0x02
#define COP_PSTORE  0x03
#define COP_KINIT   0x04
#define COP_KABSORB 0x05
#define COP_KSQUEEZE 0x06
#define COP_GENA    0x07
#define COP_NOISE   0x08
#define COP_NTT     0x09
#define COP_INTT    0x0A
#define COP_BASEMUL 0x0B
#define COP_PADD    0x0C
#define COP_PSUB    0x0D
#define COP_PZERO   0x0E
#define COP_PWRC    0x10
#define COP_PRDC    0x11

/* PSTAT selectors. */
#define COP_STAT_STATUS   0  /* bit 0 busy, bit 1 error, bits 15:8 queue level */
#define COP_STAT_BUSYCYC  1  /* cycles the executor has been busy since reset */
#define COP_STAT_EXECCNT  2  /* instructions executed since reset */
#define COP_STAT_KILLCNT  3  /* queued instructions killed by CVA6 (flushed, never executed) */

/* Descriptor fields (rs2), matching mlkem_cop_pkg::desc_t. */
#define MLKEM_DESC_DST(s)  ((uint64_t)((s) & 31) << 0)
#define MLKEM_DESC_SA(s)   ((uint64_t)((s) & 31) << 5)
#define MLKEM_DESC_SB(s)   ((uint64_t)((s) & 31) << 10)
#define MLKEM_DESC_D(d)    ((uint64_t)((d) & 15) << 15)
#define MLKEM_DESC_ACC     ((uint64_t)1 << 19)
#define MLKEM_DESC_CMP     ((uint64_t)1 << 20)
#define MLKEM_DESC_N0(x)   ((uint64_t)((x) & 255) << 24)
#define MLKEM_DESC_N1(x)   ((uint64_t)((x) & 255) << 32)
#define MLKEM_DESC_LEN(x)  ((uint64_t)((x) & 0xFFFFFF) << 40)

#ifdef MLKEM_COP_EMU
/* Host build: every instruction is executed at once by the C emulator in
 * sw/lib/cop_emu.c (same descriptor decoding as the hardware). Used to check
 * driver code such as mlkem_hw.c against the KAT files in seconds. */
uint64_t cop_emu_exec(unsigned f7, uint64_t rs1, uint64_t rs2);
#define COP_INSN_RD(f7, rs1, rs2) cop_emu_exec((f7), (uint64_t)(rs1), (uint64_t)(rs2))
#define COP_INSN(f7, rs1, rs2)    ((void)cop_emu_exec((f7), (uint64_t)(rs1), (uint64_t)(rs2)))
#else
/* Issue one instruction. The "memory" clobber keeps the compiler from moving
 * loads and stores across co-processor instructions. */
#define COP_INSN_RD(f7, rs1, rs2) ({                                          \
    uint64_t _rd;                                                             \
    __asm__ volatile(".insn r 0x0B, 0, %c1, %0, %2, %3"                       \
                     : "=r"(_rd) : "i"(f7), "r"((uint64_t)(rs1)),             \
                       "r"((uint64_t)(rs2)) : "memory");                      \
    _rd; })

#define COP_INSN(f7, rs1, rs2)                                                \
    __asm__ volatile(".insn r 0x0B, 0, %c0, x0, %1, %2"                       \
                     : : "i"(f7), "r"((uint64_t)(rs1)), "r"((uint64_t)(rs2))  \
                     : "memory")
#endif

/* Wait until every earlier co-processor instruction has finished; returns status. */
static inline uint64_t cop_sync(void) { return COP_INSN_RD(COP_PSYNC, 0, 0); }

/* Read a status word or counter without waiting. */
static inline uint64_t cop_stat(unsigned sel) { return COP_INSN_RD(COP_PSTAT, 0, sel); }

/* slot dst = 0 */
static inline void cop_zero(unsigned dst) { COP_INSN(COP_PZERO, 0, MLKEM_DESC_DST(dst)); }

/* slot dst = slot a + slot b (mod q) */
static inline void cop_add(unsigned dst, unsigned a, unsigned b) {
    COP_INSN(COP_PADD, 0, MLKEM_DESC_DST(dst) | MLKEM_DESC_SA(a) | MLKEM_DESC_SB(b));
}

/* slot dst = slot a - slot b (mod q) */
static inline void cop_sub(unsigned dst, unsigned a, unsigned b) {
    COP_INSN(COP_PSUB, 0, MLKEM_DESC_DST(dst) | MLKEM_DESC_SA(a) | MLKEM_DESC_SB(b));
}

/* Debug access: write / read one coefficient of a slot through registers. */
static inline void cop_wrc(unsigned slot, unsigned idx, uint16_t v) {
    COP_INSN(COP_PWRC, v, MLKEM_DESC_DST(slot) | MLKEM_DESC_N0(idx));
}
static inline uint16_t cop_rdc(unsigned slot, unsigned idx) {
    return (uint16_t)COP_INSN_RD(COP_PRDC, 0, MLKEM_DESC_SA(slot) | MLKEM_DESC_N0(idx));
}

/* slot dst <- ByteDecode_d(32*d bytes at addr), then Decompress_d if decompress.
 * addr must be 8-byte aligned. Data written by the CPU must be made visible
 * first (cop_publish or cop_fence). */
static inline void cop_load(unsigned dst, const void *addr, unsigned d, int decompress) {
    COP_INSN(COP_PLOAD, (uintptr_t)addr,
             MLKEM_DESC_DST(dst) | MLKEM_DESC_D(d) | (decompress ? MLKEM_DESC_CMP : 0));
}

/* 32*d bytes at addr <- ByteEncode_d(slot src), after Compress_d if compress.
 * addr must be 8-byte aligned. The CPU sees the bytes after cop_sync() and
 * cop_acquire() (or cop_fence()). */
static inline void cop_store(void *addr, unsigned src, unsigned d, int compress) {
    COP_INSN(COP_PSTORE, (uintptr_t)addr,
             MLKEM_DESC_SA(src) | MLKEM_DESC_D(d) | (compress ? MLKEM_DESC_CMP : 0));
}

/* Keccak modes for cop_kinit(). */
#define COP_SHA3_256  0
#define COP_SHA3_512  1
#define COP_SHAKE128  2
#define COP_SHAKE256  3

/* Reset the co-processor sponge for the given mode. */
static inline void cop_kinit(unsigned mode) { COP_INSN(COP_KINIT, 0, MLKEM_DESC_N1(mode)); }

/* Absorb len bytes from memory (any alignment). */
static inline void cop_kabsorb(const void *in, uint32_t len) {
    COP_INSN(COP_KABSORB, (uintptr_t)in, MLKEM_DESC_LEN(len));
}

/* Squeeze len bytes to memory (any alignment); the first call pads. */
static inline void cop_ksqueeze(void *out, uint32_t len) {
    COP_INSN(COP_KSQUEEZE, (uintptr_t)out, MLKEM_DESC_LEN(len));
}

/* One-shot hash; the result is visible to the CPU after cop_sync(); cop_fence(). */
static inline void cop_hash(unsigned mode, void *out, uint32_t outlen, const void *in, uint32_t inlen) {
    cop_kinit(mode);
    cop_kabsorb(in, inlen);
    cop_ksqueeze(out, outlen);
}

/* slot dst = SampleNTT(SHAKE128(rho || j || i)): matrix entry A[i][j] as in
 * gen_matrix() of mlkem.c (pass j, i in that order, as sample_ntt does).
 * rho is 32 bytes at any address. Overwrites the co-processor sponge. */
static inline void cop_gena(unsigned dst, const void *rho, unsigned j, unsigned i) {
    COP_INSN(COP_GENA, (uintptr_t)rho, MLKEM_DESC_DST(dst) | MLKEM_DESC_N0(j) | MLKEM_DESC_N1(i));
}

/* slot dst = CBD_eta(PRF_eta(sigma, nonce)) = cbd(prf(sigma, nonce)) in mlkem.c,
 * eta = 2 or 3. sigma is 32 bytes at any address. Overwrites the sponge. */
static inline void cop_noise(unsigned dst, const void *sigma, unsigned nonce, unsigned eta) {
    COP_INSN(COP_NOISE, (uintptr_t)sigma, MLKEM_DESC_DST(dst) | MLKEM_DESC_N0(nonce) | MLKEM_DESC_N1(eta));
}

/* slot dst = NTT(slot dst), in place (ntt() in mlkem.c). */
static inline void cop_ntt(unsigned dst) { COP_INSN(COP_NTT, 0, MLKEM_DESC_DST(dst)); }

/* slot dst = NTT^-1(slot dst), in place, including * 128^-1 (invntt() in mlkem.c). */
static inline void cop_intt(unsigned dst) { COP_INSN(COP_INTT, 0, MLKEM_DESC_DST(dst)); }

/* slot dst = (acc ? slot dst : 0) + slot a o slot b in the NTT domain
 * (basemul_acc() in mlkem.c with acc = 1, after memset 0 with acc = 0). */
static inline void cop_basemul(unsigned dst, unsigned a, unsigned b, int acc) {
    COP_INSN(COP_BASEMUL, 0, MLKEM_DESC_DST(dst) | MLKEM_DESC_SA(a) | MLKEM_DESC_SB(b) |
                             (acc ? MLKEM_DESC_ACC : 0));
}

/* ---------------------------------------------------------------- coherency
 * The co-processor reads and writes memory over its own AXI port, not through
 * the CVA6 D-cache (write-through HPDcache with a write buffer). In the
 * mlkem_cv64a6 configuration (DcacheFlushOnFence = 0, DcacheFlushOnFenceI = 1):
 *
 * Per line (mlkem_hw.c):
 *   cop_publish(p, n)  before the co-processor reads data the CPU wrote.
 *                      One cbo.clean: the HPDcache executes a CMO only after
 *                      its whole write buffer has drained to memory
 *                      (hpdcache_ctrl_pe.sv), so a single CMO makes every
 *                      earlier store visible. The CBO keeps its store-buffer
 *                      entry until the cache answers, and the fence waits for
 *                      the store buffer to empty, so the co-processor
 *                      instructions that follow (committed at retirement)
 *                      start only after the data has reached memory.
 *   cop_acquire(p, n)  after cop_sync(), before the CPU reads what the
 *                      co-processor wrote: cbo.inval of every line of
 *                      [p, p+n). Loads to a line wait for a pending CBO on the
 *                      same line in the store buffer, so no fence is needed.
 *                      Use only on buffers the co-processor writes: the
 *                      invalidate is safe with a write-through cache (no line
 *                      is ever dirty), but a partial line next to the buffer
 *                      is dropped from the cache as well.
 * Whole cache (simple tests):
 *   cop_fence()        fence.i: drains the store buffer, flushes and
 *                      invalidates the whole D-cache (and the I-cache).
 *                      Valid in both directions; costs refills afterwards.
 */
#define COP_DCACHE_LINE 16   /* DcacheLineWidth = 128 bits */

#ifdef MLKEM_COP_EMU
static inline void cop_fence(void) {}
static inline void cop_publish(const void *p, unsigned long n) { (void)p; (void)n; }
static inline void cop_acquire(const void *p, unsigned long n) { (void)p; (void)n; }
#else
static inline void cop_fence(void) { __asm__ volatile("fence.i" ::: "memory"); }

static inline void cop_publish(const void *p, unsigned long n) {
    if (n == 0) return;
    /* cbo.clean 0(p): MISC-MEM, funct3 2, imm 1 */
    __asm__ volatile(".insn i 0x0F, 2, x0, %0, 1\n\tfence rw, rw" : : "r"(p) : "memory");
}

static inline void cop_acquire(const void *p, unsigned long n) {
    uintptr_t a = (uintptr_t)p & ~(uintptr_t)(COP_DCACHE_LINE - 1);
    uintptr_t e = (uintptr_t)p + n;
    for (; a < e; a += COP_DCACHE_LINE)
        __asm__ volatile(".insn i 0x0F, 2, x0, %0, 0" : : "r"(a) : "memory");  /* cbo.inval 0(a) */
}
#endif

#endif
