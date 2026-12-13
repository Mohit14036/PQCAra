/* Phase 4 test of the ML-KEM co-processor on CVA6 (bare metal).
 *
 * Checks GENA and NOISE against sample_ntt() and prf() + cbd() of mlkem.c:
 *   - GENA for all 9 entries (i, j) of a K = 3 matrix, for two seeds rho
 *   - NOISE for eta = 2 and eta = 3, nonces 0..5
 *   - a hash with KINIT after GENA/NOISE (the sponge is re-initialised)
 *   - cycles of one GENA and one NOISE against the C code on CVA6
 * Returns 0 when every check passes.
 */
#include <stdint.h>
#include <stddef.h>
#include "mlkem_cop.h"
#include "uart_print.h"
#include "ref_keccak.h"

#define N 256
#define Q 3329

/* ---------------------------------------------------- C reference (mlkem.c) */
/* Algorithm 7: rejection-sample a uniform NTT-domain polynomial. */
static void sample_ntt(uint16_t *a, const uint8_t rho[32], uint8_t j, uint8_t i) {
    uint8_t in[34], b[3]; keccak_t k;
    for (int t = 0; t < 32; t++) in[t] = rho[t];
    in[32] = j; in[33] = i;
    kec_init(&k, 168); kec_absorb(&k, in, 34); kec_finalize(&k, 0x1f);
    int n = 0;
    while (n < N) {
        kec_squeeze(&k, b, 3);
        unsigned d1 = b[0] + 256u * (b[1] & 15), d2 = (b[1] >> 4) + 16u * b[2];
        if (d1 < Q) a[n++] = d1;
        if (d2 < Q && n < N) a[n++] = d2;
    }
}

/* Algorithm 8: centred binomial sampling, buf has 64*eta bytes. */
static void cbd(uint16_t *f, const uint8_t *buf, int eta) {
    for (int i = 0; i < N; i++) {
        int x = 0, y = 0, base = 2 * i * eta;
        for (int j = 0; j < eta; j++) {
            x += (buf[(base + j) >> 3] >> ((base + j) & 7)) & 1;
            y += (buf[(base + eta + j) >> 3] >> ((base + eta + j) & 7)) & 1;
        }
        f[i] = (x - y + Q) % Q;
    }
}

static void prf(uint8_t *out, int eta, const uint8_t s[32], uint8_t b) {
    uint8_t in[33];
    for (int t = 0; t < 32; t++) in[t] = s[t];
    in[32] = b;
    ref_hash(3, out, 64 * eta, in, 33);
}

/* ---------------------------------------------------- test data */
static uint8_t seed[2][32 + 8] __attribute__((aligned(64)));
static uint16_t ref[N];
static uint8_t buf[64 * 3];
static uint8_t msg[64] __attribute__((aligned(64)));
static uint8_t dig[48] __attribute__((aligned(64)));
static uint8_t dig_ref[32];

static uint32_t lfsr = 0x2545F491u;
static uint32_t rnd(void) { lfsr ^= lfsr << 13; lfsr ^= lfsr >> 17; lfsr ^= lfsr << 5; return lfsr; }
static inline uint64_t rdcycle(void) { uint64_t c; __asm__ volatile("rdcycle %0" : "=r"(c)); return c; }

static int fail;

static int check_slot(unsigned s, const uint16_t *e) {
    int bad = 0;
    for (int i = 0; i < N; i++) {
        uint16_t g = cop_rdc(s, i);
        if (g != e[i]) {
            if (bad < 3) {
                uart_puts("  coef "); uart_putu(i); uart_puts(" got "); uart_putu(g);
                uart_puts(" expected "); uart_putu(e[i]); uart_puts("\n");
            }
            bad++;
        }
    }
    return bad;
}

int main(void) {
    /* Seeds; the second one starts 3 bytes into its buffer (unaligned). */
    for (int s = 0; s < 2; s++)
        for (int t = 0; t < 40; t++) seed[s][t] = rnd();
    const uint8_t *rho[2] = {seed[0], seed[1] + 3};
    cop_fence();

    /* ---- GENA: A[i][j] = SampleNTT(rho, j, i), all 9 entries, two seeds */
    for (int s = 0; s < 2; s++) {
        int bad = 0;
        for (unsigned i = 0; i < 3; i++)
            for (unsigned j = 0; j < 3; j++) {
                cop_gena(20, rho[s], j, i);
                sample_ntt(ref, rho[s], (uint8_t)j, (uint8_t)i);
                int b = check_slot(20, ref);
                if (b) {
                    uart_puts("  GENA mismatch at i="); uart_putu(i); uart_puts(" j="); uart_putu(j); uart_puts("\n");
                }
                bad += b;
            }
        uart_puts(s ? "GENA 3x3, unaligned rho: " : "GENA 3x3, aligned rho: ");
        uart_puts(bad ? "FAIL\n" : "ok\n");
        fail += bad != 0;
    }

    /* ---- NOISE: eta 2 and 3, nonces 0..5 */
    for (int eta = 2; eta <= 3; eta++) {
        int bad = 0;
        for (unsigned nonce = 0; nonce < 6; nonce++) {
            const uint8_t *sigma = rho[nonce & 1];
            cop_noise(21, sigma, nonce, eta);
            prf(buf, eta, sigma, (uint8_t)nonce);
            cbd(ref, buf, eta);
            int b = check_slot(21, ref);
            if (b) {
                uart_puts("  NOISE mismatch at nonce="); uart_putu(nonce); uart_puts("\n");
            }
            bad += b;
        }
        uart_puts(eta == 2 ? "NOISE eta=2: " : "NOISE eta=3: ");
        uart_puts(bad ? "FAIL\n" : "ok\n");
        fail += bad != 0;
    }

    /* ---- the plain hash instructions still work after GENA / NOISE */
    {
        for (int t = 0; t < 64; t++) msg[t] = rnd();
        cop_fence();
        cop_gena(22, rho[0], 1, 2);
        cop_hash(COP_SHA3_256, dig, 32, msg, 64);
        cop_sync();
        cop_fence();
        ref_hash(0, dig_ref, 32, msg, 64);
        int bad = 0;
        for (int t = 0; t < 32; t++) bad += dig[t] != dig_ref[t];
        uart_puts(bad ? "KINIT after GENA: FAIL\n" : "KINIT after GENA: ok\n");
        fail += bad != 0;
    }

    /* ---- cycles: one GENA and one NOISE(eta=2), co-processor vs C on CVA6 */
    {
        cop_sync();
        uint64_t b0 = cop_stat(COP_STAT_BUSYCYC);
        uint64_t t0 = rdcycle();
        cop_gena(23, rho[0], 0, 0);
        cop_sync();
        uint64_t t1 = rdcycle();
        uint64_t b1 = cop_stat(COP_STAT_BUSYCYC);
        cop_noise(24, rho[0], 0, 2);
        cop_sync();
        uint64_t t2 = rdcycle();
        uint64_t b2 = cop_stat(COP_STAT_BUSYCYC);
        sample_ntt(ref, rho[0], 0, 0);
        uint64_t t3 = rdcycle();
        prf(buf, 2, rho[0], 0);
        cbd(ref, buf, 2);
        uint64_t t4 = rdcycle();
        uart_puts("GENA:  "); uart_putu(t1 - t0); uart_puts(" CPU cycles ("); uart_putu(b1 - b0);
        uart_puts(" busy), C on CVA6: "); uart_putu(t3 - t2); uart_puts("\n");
        uart_puts("NOISE: "); uart_putu(t2 - t1); uart_puts(" CPU cycles ("); uart_putu(b2 - b1);
        uart_puts(" busy), C on CVA6: "); uart_putu(t4 - t3); uart_puts("\n");
    }

    uint64_t st = cop_stat(COP_STAT_STATUS);
    if (st & 2) { uart_puts("AXI error flagged\n"); fail++; }
    uart_puts(fail ? "Phase 4 test: FAILED\n" : "Phase 4 test: PASSED\n");
    uart_flush();
    return fail != 0;
}
