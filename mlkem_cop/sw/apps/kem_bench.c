/* KEM benchmark: ML-KEM KeyGen / Encaps / Decaps on CVA6 + co-processor for the
 * parameter set chosen at compile time (DEFINES="MLKEM_K=2", 3 or 4).
 *
 * The results are checked against the reference code (bench_vectors.h, made by
 * sw/tools/gen_bench.c from mlkem_c): SHA3-256 of pk, sk and ct, the shared
 * secret, Decaps of the valid ciphertext and implicit rejection of a tampered
 * one. The sequence runs twice; the cycles reported are those of the second
 * pass (instruction and data caches warm, as with tightly coupled memory).
 * Returns 0 when every check passes.
 */
#include <stdint.h>
#include "mlkem.h"
#include "mlkem_cop.h"
#include "uart_print.h"
#include "bench_vectors.h"

static uint8_t pk[MLKEM_PK_BYTES] __attribute__((aligned(8)));
static uint8_t sk[MLKEM_SK_BYTES] __attribute__((aligned(8)));
static uint8_t ct[MLKEM_CT_BYTES] __attribute__((aligned(8)));
static uint8_t ss[32], ss2[32], ss3[32], h[32];

static int eq(const uint8_t *a, const uint8_t *b, unsigned n) {
    uint8_t d = 0;
    for (unsigned i = 0; i < n; i++) d |= a[i] ^ b[i];
    return d == 0;
}
static inline uint64_t rdcycle(void) { uint64_t c; __asm__ volatile("rdcycle %0" : "=r"(c)); return c; }
static uint64_t busy(void) { cop_sync(); return cop_stat(COP_STAT_BUSYCYC); }

int main(void) {
    int fail = 0;
    uint64_t c[3] = {0}, b[3] = {0};

    for (int pass = 0; pass < 2; pass++) {
        uint64_t t0 = rdcycle(), u0 = busy();
        mlkem_keygen_derand(pk, sk, bv_d, bv_z);
        uint64_t t1 = rdcycle(), u1 = busy();
        int r = mlkem_encaps_derand(ct, ss, pk, bv_m);
        uint64_t t2 = rdcycle(), u2 = busy();
        mlkem_decaps(ss2, ct, sk);
        uint64_t t3 = rdcycle(), u3 = busy();
        c[0] = t1 - t0; c[1] = t2 - t1; c[2] = t3 - t2;
        b[0] = u1 - u0; b[1] = u2 - u1; b[2] = u3 - u2;

        int ok = r == 0;
        sha3_256(h, pk, MLKEM_PK_BYTES); ok &= eq(h, bv_h_pk, 32);
        sha3_256(h, sk, MLKEM_SK_BYTES); ok &= eq(h, bv_h_sk, 32);
        sha3_256(h, ct, MLKEM_CT_BYTES); ok &= eq(h, bv_h_ct, 32);
        ok &= eq(ss, bv_ss, 32) && eq(ss2, bv_ss, 32);
        ct[3] ^= 0x40;
        mlkem_decaps(ss3, ct, sk);
        ok &= eq(ss3, bv_ssbad, 32);
        if (!ok) { uart_puts("pass "); uart_putu(pass); uart_puts(": MISMATCH\n"); }
        fail += !ok;
    }

    uart_puts("ML-KEM K="); uart_putu(MLKEM_K); uart_puts("\n");
    uart_puts("KeyGen: "); uart_putu(c[0]); uart_puts(" CPU cycles ("); uart_putu(b[0]); uart_puts(" co-processor busy)\n");
    uart_puts("Encaps: "); uart_putu(c[1]); uart_puts(" CPU cycles ("); uart_putu(b[1]); uart_puts(" co-processor busy)\n");
    uart_puts("Decaps: "); uart_putu(c[2]); uart_puts(" CPU cycles ("); uart_putu(b[2]); uart_puts(" co-processor busy)\n");
    uart_puts(fail ? "KEM bench test: FAILED\n" : "KEM bench test: PASSED\n");
    uart_flush();
    return fail != 0;
}
