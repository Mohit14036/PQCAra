/* Power benchmark: the workload whose switching activity is recorded for
 * Vivado's power analysis (mlkem_cop/power).
 *
 * One warm-up KeyGen / Encaps / Decaps with every check of kem_bench (hashes of
 * pk, sk and ct against bench_vectors.h, the shared secret, implicit
 * rejection), then ITER further rounds of KeyGen + Encaps + Decaps back to
 * back with no checks in between, and a final check of their results.
 *
 * It prints the rdcycle stamps that bound the measured windows:
 *   WIN keygen <start> <end>     first measured KeyGen
 *   WIN encaps <start> <end>     first measured Encaps
 *   WIN decaps <start> <end>     first measured Decaps
 *   WIN loop   <start> <end>     all ITER rounds
 * The cycle numbers count from the release of reset, like the SAIF window of
 * the power model (ariane_tb_saif.cpp, mlkem_soc_tb.cpp). The program is
 * deterministic, so a plain run gives the windows for the traced run.
 * Build with DEFINES="MLKEM_K=2|3|4 [ITER=n]".
 */
#include <stdint.h>
#include "mlkem.h"
#include "mlkem_cop.h"
#include "uart_print.h"
#include "bench_vectors.h"

#ifndef ITER
#define ITER 4
#endif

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

/* Results of one KeyGen + Encaps + Decaps against the reference values. */
static int check(void) {
    int ok = 1;
    sha3_256(h, pk, MLKEM_PK_BYTES); ok &= eq(h, bv_h_pk, 32);
    sha3_256(h, sk, MLKEM_SK_BYTES); ok &= eq(h, bv_h_sk, 32);
    sha3_256(h, ct, MLKEM_CT_BYTES); ok &= eq(h, bv_h_ct, 32);
    ok &= eq(ss, bv_ss, 32) && eq(ss2, bv_ss, 32);
    return ok;
}

static void win(const char *name, uint64_t a, uint64_t b) {
    uart_puts("WIN "); uart_puts(name); uart_puts(" ");
    uart_putu(a); uart_puts(" "); uart_putu(b); uart_puts("\n");
}

int main(void) {
    uint64_t t[4], t_end;
    int ok, r = 0;

    /* Warm-up round with all checks, including implicit rejection. */
    mlkem_keygen_derand(pk, sk, bv_d, bv_z);
    r |= mlkem_encaps_derand(ct, ss, pk, bv_m);
    mlkem_decaps(ss2, ct, sk);
    ok = (r == 0) && check();
    ct[3] ^= 0x40;
    mlkem_decaps(ss3, ct, sk);
    ok &= eq(ss3, bv_ssbad, 32);
    ct[3] ^= 0x40;

    /* Measured rounds, back to back. Each mlkem_* call returns only when the
     * co-processor has finished its part, so a window covers one operation. */
    t[0] = rdcycle();
    for (int i = 0; i < ITER; i++) {
        mlkem_keygen_derand(pk, sk, bv_d, bv_z);
        if (i == 0) t[1] = rdcycle();
        r |= mlkem_encaps_derand(ct, ss, pk, bv_m);
        if (i == 0) t[2] = rdcycle();
        mlkem_decaps(ss2, ct, sk);
        if (i == 0) t[3] = rdcycle();
    }
    t_end = rdcycle();
    ok &= (r == 0) && check();

    uart_puts("ML-KEM K="); uart_putu(MLKEM_K); uart_puts(" ITER="); uart_putu(ITER); uart_puts("\n");
    win("keygen", t[0], t[1]);
    win("encaps", t[1], t[2]);
    win("decaps", t[2], t[3]);
    win("loop", t[0], t_end);
    uart_puts(ok ? "power bench test: PASSED\n" : "power bench test: FAILED\n");
    uart_flush();
    return !ok;
}
