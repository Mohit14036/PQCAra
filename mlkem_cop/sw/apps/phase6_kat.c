/* Phase 6 test: ML-KEM-768 NIST KATs on CVA6 + co-processor (bare metal).
 *
 * Runs mlkem_hw.c (the mlkem.h API on the co-processor) over the vectors in
 * kat_vectors.h, with the same checks as mlkem_c/kat_test.c:
 *   KeyGen(coins) == (pk, sk), Encaps(pk, m) == (ct, ss),
 *   Decaps(ct, sk) == ssdec, Decaps(ctbad, sk) == ssbad (implicit rejection)
 * and then:
 *   - the same for vector 0 with every buffer at an odd address (staging path)
 *   - Encaps rejects a pk with a coefficient >= q; Decaps rejects a corrupted sk
 *   - cycles of KeyGen, Encaps and Decaps (CPU cycles and co-processor busy)
 * Returns 0 when every check passes.
 */
#include <stdint.h>
#include "mlkem.h"
#include "mlkem_cop.h"
#include "uart_print.h"
#include "kat_vectors.h"

/* Number of vectors to run; the simulation takes roughly a minute per vector. */
#ifndef KAT_RUN
#define KAT_RUN KAT_COUNT
#endif

static uint8_t pk[MLKEM_PK_BYTES] __attribute__((aligned(8)));
static uint8_t sk[MLKEM_SK_BYTES] __attribute__((aligned(8)));
static uint8_t ct[MLKEM_CT_BYTES] __attribute__((aligned(8)));
static uint8_t ss[32], ss2[32], ss3[32];
/* Odd-address copies for the unaligned run. */
static uint8_t raw[MLKEM_PK_BYTES + MLKEM_SK_BYTES + 2 * MLKEM_CT_BYTES + 64] __attribute__((aligned(8)));

static int eq(const uint8_t *a, const uint8_t *b, unsigned n) {
    uint8_t d = 0;
    for (unsigned i = 0; i < n; i++) d |= a[i] ^ b[i];
    return d == 0;
}
static void copy(uint8_t *d, const uint8_t *s, unsigned n) { for (unsigned i = 0; i < n; i++) d[i] = s[i]; }
static inline uint64_t rdcycle(void) { uint64_t c; __asm__ volatile("rdcycle %0" : "=r"(c)); return c; }
static uint64_t busy(void) { cop_sync(); return cop_stat(COP_STAT_BUSYCYC); }

static int fail;
static void result(const char *what, int ok) {
    uart_puts(what); uart_puts(ok ? ": ok\n" : ": FAIL\n");
    fail += !ok;
}

int main(void) {
    int pass = 0;
    uint64_t c_kg = 0, c_en = 0, c_de = 0, b_kg = 0, b_en = 0, b_de = 0;

    for (int v = 0; v < KAT_RUN; v++) {
        const kat_vector_t *k = &kat_vectors[v];
        uint64_t t0 = rdcycle(), u0 = busy();
        mlkem_keygen_derand(pk, sk, k->coins, k->coins + 32);
        uint64_t t1 = rdcycle(), u1 = busy();
        int r = mlkem_encaps_derand(ct, ss, k->pk, k->m);
        uint64_t t2 = rdcycle(), u2 = busy();
        mlkem_decaps(ss2, k->ct, k->sk);
        uint64_t t3 = rdcycle(), u3 = busy();
        mlkem_decaps(ss3, k->ctbad, k->sk);
        if (v == 0) { c_kg = t1 - t0; c_en = t2 - t1; c_de = t3 - t2; b_kg = u1 - u0; b_en = u2 - u1; b_de = u3 - u2; }

        int ok_pk = eq(pk, k->pk, MLKEM_PK_BYTES), ok_sk = eq(sk, k->sk, MLKEM_SK_BYTES);
        int ok_ct = r == 0 && eq(ct, k->ct, MLKEM_CT_BYTES), ok_ss = eq(ss, k->ss, 32);
        int ok_dec = eq(ss2, k->ssdec, 32), ok_bad = eq(ss3, k->ssbad, 32);
        int good = ok_pk && ok_sk && ok_ct && ok_ss && ok_dec && ok_bad;
        if (!good) {
            uart_puts("vector "); uart_putu(v); uart_puts(": MISMATCH (pk "); uart_putu(ok_pk);
            uart_puts(" sk "); uart_putu(ok_sk); uart_puts(" ct "); uart_putu(ok_ct);
            uart_puts(" ss "); uart_putu(ok_ss); uart_puts(" dec "); uart_putu(ok_dec);
            uart_puts(" bad "); uart_putu(ok_bad); uart_puts(")\n");
        }
        pass += good;
    }
    uart_puts("KAT: "); uart_putu(pass); uart_puts(" / "); uart_putu(KAT_RUN); uart_puts(" pass\n");
    fail += pass != KAT_RUN;

    /* ---- vector 0 with every buffer at an odd address */
    {
        const kat_vector_t *k = &kat_vectors[0];
        uint8_t *upk = raw + 1, *usk = upk + MLKEM_PK_BYTES + 2, *uct = usk + MLKEM_SK_BYTES + 2;
        uint8_t *uct_in = uct + MLKEM_CT_BYTES + 2;
        mlkem_keygen_derand(upk, usk, k->coins, k->coins + 32);
        int ok = eq(upk, k->pk, MLKEM_PK_BYTES) && eq(usk, k->sk, MLKEM_SK_BYTES);
        int r = mlkem_encaps_derand(uct, ss, upk, k->m);
        ok = ok && r == 0 && eq(uct, k->ct, MLKEM_CT_BYTES) && eq(ss, k->ss, 32);
        copy(uct_in, k->ct, MLKEM_CT_BYTES);
        mlkem_decaps(ss2, uct_in, usk);
        ok = ok && eq(ss2, k->ssdec, 32);
        result("unaligned buffers", ok);
    }

    /* ---- input checks */
    {
        const kat_vector_t *k = &kat_vectors[0];
        copy(pk, k->pk, MLKEM_PK_BYTES);
        pk[1] |= 0x0F; pk[0] = 0xFF;                 /* coefficient 0 = 4095 >= q */
        result("Encaps rejects pk with coefficient >= q", mlkem_encaps_derand(ct, ss, pk, k->m) == -1);
        copy(sk, k->sk, MLKEM_SK_BYTES);
        sk[384 * MLKEM_K + 5] ^= 1;                 /* ek inside sk no longer matches H(ek) */
        result("Decaps rejects sk with wrong H(ek)", mlkem_decaps(ss, k->ct, sk) == -1);
    }

    uart_puts("KeyGen: "); uart_putu(c_kg); uart_puts(" CPU cycles ("); uart_putu(b_kg); uart_puts(" co-processor busy)\n");
    uart_puts("Encaps: "); uart_putu(c_en); uart_puts(" CPU cycles ("); uart_putu(b_en); uart_puts(" co-processor busy)\n");
    uart_puts("Decaps: "); uart_putu(c_de); uart_puts(" CPU cycles ("); uart_putu(b_de); uart_puts(" co-processor busy)\n");

    uart_puts(fail ? "Phase 6 test: FAILED\n" : "Phase 6 test: PASSED\n");
    uart_flush();
    return fail != 0;
}
