/* Host generator of sw/apps/bench_vectors.h: expected KeyGen / Encaps /
 * Decaps results of the reference code (mlkem_c) for one fixed input set,
 * for the parameter set chosen with -DMLKEM_K. Build and run once per K:
 *   cc -O2 -DMLKEM_K=2 -I../../../mlkem_c gen_bench.c ../../../mlkem_c/mlkem.c && ./a.out
 * The output is one #if MLKEM_K == k block; bench_vectors.h holds K = 2, 3, 4.
 * Results are compared through SHA3-256 digests to keep the header small. */
#include <stdio.h>
#include <stdint.h>
#include "mlkem.h"

static void arr(const char *name, const uint8_t *p, int n) {
    printf("static const uint8_t %s[%d] = {", name, n);
    for (int i = 0; i < n; i++) printf("%s0x%02x", i == 0 ? "\n    " : (i % 16 ? ", " : ",\n    "), p[i]);
    printf("\n};\n");
}

int main(void) {
    static uint8_t pk[MLKEM_PK_BYTES], sk[MLKEM_SK_BYTES], ct[MLKEM_CT_BYTES];
    uint8_t d[32], z[32], m[32], ss[32], ssbad[32], h[32];
    for (int i = 0; i < 32; i++) { d[i] = (uint8_t)(7 * i + 1); z[i] = (uint8_t)(13 * i + 5); m[i] = (uint8_t)(31 * i + 9); }
    mlkem_keygen_derand(pk, sk, d, z);
    mlkem_encaps_derand(ct, ss, pk, m);
    ct[3] ^= 0x40;                               /* tampered ciphertext: implicit rejection */
    mlkem_decaps(ssbad, ct, sk);
    ct[3] ^= 0x40;
    printf("#if MLKEM_K == %d\n", MLKEM_K);
    arr("bv_d", d, 32); arr("bv_z", z, 32); arr("bv_m", m, 32);
    sha3_256(h, pk, MLKEM_PK_BYTES); arr("bv_h_pk", h, 32);
    sha3_256(h, sk, MLKEM_SK_BYTES); arr("bv_h_sk", h, 32);
    sha3_256(h, ct, MLKEM_CT_BYTES); arr("bv_h_ct", h, 32);
    arr("bv_ss", ss, 32); arr("bv_ssbad", ssbad, 32);
    printf("#endif\n");
    return 0;
}
