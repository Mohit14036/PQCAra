/* Phase 3 test of the ML-KEM co-processor on CVA6 (bare metal).
 *
 * Checks KINIT / KABSORB / KSQUEEZE against the Keccak code of mlkem.c:
 *   - SHA3-256("abc") against the published digest
 *   - all four modes, input lengths around every rate boundary, inputs and
 *     outputs at every byte alignment, bytes around the output untouched
 *   - absorbing in several pieces and squeezing in several pieces
 *   - H(ek) (SHA3-256 of 1184 bytes) timed against the C code on CVA6
 * Returns 0 when every check passes.
 */
#include <stdint.h>
#include <stddef.h>
#include "mlkem_cop.h"
#include "uart_print.h"

#include "ref_keccak.h"

/* ---------------------------------------------------- test data */
static uint8_t in[1200 + 16] __attribute__((aligned(64)));
static uint8_t out[520 + 32] __attribute__((aligned(64)));
static uint8_t ref[520];

static uint32_t lfsr = 0x9E3779B9u;
static uint32_t rnd(void) { lfsr ^= lfsr << 13; lfsr ^= lfsr >> 17; lfsr ^= lfsr << 5; return lfsr; }
static inline uint64_t rdcycle(void) { uint64_t c; __asm__ volatile("rdcycle %0" : "=r"(c)); return c; }

static int fail, cases;

/* Compare outlen bytes at o with ref and check 8 guard bytes (0xA5) on both sides. */
static int check_out(const uint8_t *o, unsigned outlen) {
    int bad = 0;
    for (unsigned i = 0; i < outlen; i++) bad += o[i] != ref[i];
    for (unsigned i = 1; i <= 8; i++) bad += (o[-(int)i] != 0xA5) + (o[outlen + i - 1] != 0xA5);
    return bad;
}

static void prep_out(unsigned off, unsigned outlen) {
    for (unsigned i = 0; i < sizeof out; i++) out[i] = 0xA5;
    (void)off; (void)outlen;
    cop_fence();
}

static void one_case(unsigned mode, unsigned inlen, unsigned inoff, unsigned outlen, unsigned outoff) {
    uint8_t *ip = in + inoff, *op = out + 16 + outoff;
    for (unsigned i = 0; i < inlen; i++) ip[i] = rnd();
    prep_out(outoff, outlen);
    cop_hash(mode, op, outlen, ip, inlen);
    cop_sync();
    cop_fence();
    ref_hash(mode, ref, outlen, ip, inlen);
    int bad = check_out(op, outlen);
    cases++;
    if (bad) {
        fail++;
        uart_puts("  FAIL mode "); uart_putu(mode); uart_puts(" inlen "); uart_putu(inlen);
        uart_puts(" inoff "); uart_putu(inoff); uart_puts(" outlen "); uart_putu(outlen);
        uart_puts(" outoff "); uart_putu(outoff); uart_puts(": "); uart_putu(bad); uart_puts(" bad bytes\n");
    }
}

int main(void) {
    static const char *names[4] = {"SHA3-256", "SHA3-512", "SHAKE128", "SHAKE256"};

    /* ---- known answer */
    {
        static const uint8_t abc_digest[32] = {
            0x3a,0x98,0x5d,0xa7,0x4f,0xe2,0x25,0xb2,0x04,0x5c,0x17,0x2d,0x6b,0xd3,0x90,0xbd,
            0x85,0x5f,0x08,0x6e,0x3e,0x9d,0x52,0x5b,0x46,0xbf,0xe2,0x45,0x11,0x43,0x15,0x32};
        in[0] = 'a'; in[1] = 'b'; in[2] = 'c';
        prep_out(0, 32);
        cop_hash(COP_SHA3_256, out + 16, 32, in, 3);
        cop_sync(); cop_fence();
        for (int i = 0; i < 32; i++) ref[i] = abc_digest[i];
        int bad = check_out(out + 16, 32);
        uart_puts(bad ? "SHA3-256(abc): FAIL\n" : "SHA3-256(abc): ok\n");
        fail += bad != 0;
    }

    /* ---- lengths around the rate boundaries, every alignment */
    static const unsigned lens[] = {0, 1, 7, 8, 33, 34, 71, 72, 73, 135, 136, 137, 167, 168, 169, 272, 500, 1184};
    for (unsigned mode = 0; mode < 4; mode++) {
        int before = fail;
        for (unsigned l = 0; l < sizeof lens / sizeof lens[0]; l++) {
            unsigned outlen = mode == 0 ? 32 : mode == 1 ? 64 : (l % 3 == 0 ? 32 : l % 3 == 1 ? 200 : 504);
            one_case(mode, lens[l], l % 8, outlen, (l * 3) % 8);
        }
        uart_puts(names[mode]); uart_puts(fail == before ? ": ok\n" : ": FAIL\n");
    }

    /* ---- several absorbs (z then c, as in J) and several squeezes */
    {
        for (unsigned i = 0; i < 32 + 1088; i++) in[i] = rnd();
        prep_out(0, 0);
        cop_kinit(COP_SHAKE256);
        cop_kabsorb(in, 32);
        cop_kabsorb(in + 32, 1088);
        cop_ksqueeze(out + 16, 32);
        cop_sync(); cop_fence();
        ref_hash(3, ref, 32, in, 32 + 1088);
        int bad = check_out(out + 16, 32);
        uart_puts(bad ? "split absorb (J): FAIL\n" : "split absorb (J): ok\n");
        fail += bad != 0;

        prep_out(0, 0);
        cop_kinit(COP_SHAKE128);
        cop_kabsorb(in, 34);
        cop_ksqueeze(out + 16, 3);
        cop_ksqueeze(out + 16 + 3, 5);
        cop_ksqueeze(out + 16 + 8, 160);
        cop_ksqueeze(out + 16 + 168, 336);
        cop_sync(); cop_fence();
        ref_hash(2, ref, 504, in, 34);
        bad = check_out(out + 16, 504);
        uart_puts(bad ? "split squeeze (SHAKE128): FAIL\n" : "split squeeze (SHAKE128): ok\n");
        fail += bad != 0;
    }

    /* ---- H(ek): SHA3-256 over 1184 bytes, co-processor vs C on CVA6 */
    {
        for (unsigned i = 0; i < 1184; i++) in[i] = rnd();
        cop_fence();
        cop_sync();
        uint64_t b0 = cop_stat(COP_STAT_BUSYCYC);
        uint64_t t0 = rdcycle();
        cop_hash(COP_SHA3_256, out + 16, 32, in, 1184);
        cop_sync();
        uint64_t t1 = rdcycle();
        uint64_t b1 = cop_stat(COP_STAT_BUSYCYC);
        cop_fence();
        uint64_t t2 = rdcycle();
        ref_hash(0, ref, 32, in, 1184);
        uint64_t t3 = rdcycle();
        int bad = 0;
        for (int i = 0; i < 32; i++) bad += out[16 + i] != ref[i];
        fail += bad != 0;
        uart_puts(bad ? "H(ek): FAIL\n" : "H(ek): ok\n");
        uart_puts("H(ek) co-processor: "); uart_putu(t1 - t0); uart_puts(" CPU cycles ("); uart_putu(b1 - b0);
        uart_puts(" busy); C on CVA6: "); uart_putu(t3 - t2); uart_puts(" cycles\n");
    }

    uart_puts("cases: "); uart_putu(cases); uart_puts(", status "); uart_putx(cop_stat(COP_STAT_STATUS)); uart_puts("\n");
    if (cop_stat(COP_STAT_STATUS) & 2) { uart_puts("AXI error flagged\n"); fail++; }
    uart_puts(fail ? "Phase 3 test: FAILED\n" : "Phase 3 test: PASSED\n");
    uart_flush();
    return fail != 0;
}
