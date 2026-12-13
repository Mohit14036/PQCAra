#include "mlkem.h"
#include <stdio.h>
#include <string.h>

static void hex(const char *l, const uint8_t *b, size_t n) { printf("%s", l); for (size_t i = 0; i < n; i++) printf("%02x", b[i]); printf("\n"); }

int main(void) {
    int fail = 0;
    uint8_t h[32], exp[32] = {0x3a,0x98,0x5d,0xa7,0x4f,0xe2,0x25,0xb2,0x04,0x5c,0x17,0x2d,0x6b,0xd3,0x90,0xbd,
                              0x85,0x5f,0x08,0x6e,0x3e,0x9d,0x52,0x5b,0x46,0xbf,0xe2,0x45,0x11,0x43,0x15,0x32};
    sha3_256(h, (const uint8_t *)"abc", 3);
    if (memcmp(h, exp, 32)) { puts("FAIL sha3-256(abc)"); fail = 1; }

    static uint8_t pk[MLKEM_PK_BYTES], sk[MLKEM_SK_BYTES], ct[MLKEM_CT_BYTES];
    uint8_t ss1[32], ss2[32], ss3[32];
    for (int it = 0; it < 100; it++) {
        if (mlkem_keygen(pk, sk) || mlkem_encaps(ct, ss1, pk) || mlkem_decaps(ss2, ct, sk)) { puts("FAIL api"); return 1; }
        if (memcmp(ss1, ss2, 32)) { printf("FAIL roundtrip iter %d\n", it); fail = 1; }
        ct[it % MLKEM_CT_BYTES] ^= 1;                        /* tampered ciphertext */
        mlkem_decaps(ss3, ct, sk);
        if (!memcmp(ss1, ss3, 32)) { puts("FAIL tamper not rejected"); fail = 1; }
    }
    /* Deterministic vector so results can be cross-checked with another implementation. */
    uint8_t d[32], z[32], m[32];
    for (int i = 0; i < 32; i++) { d[i] = i; z[i] = 100 + i; m[i] = 200 + i; }
    mlkem_keygen_derand(pk, sk, d, z); mlkem_encaps_derand(ct, ss1, pk, m);
    uint8_t dig[32]; sha3_256(dig, pk, sizeof pk); hex("sha3(pk)=", dig, 32);
    sha3_256(dig, ct, sizeof ct); hex("sha3(ct)=", dig, 32); hex("ss=", ss1, 32);
    printf("ML-KEM-%d: pk=%d sk=%d ct=%d  %s\n", 512 * (MLKEM_K - 1) / 1 == 512 ? 512 : (MLKEM_K == 3 ? 768 : 1024),
           MLKEM_PK_BYTES, MLKEM_SK_BYTES, MLKEM_CT_BYTES, fail ? "FAILED" : "all tests passed");
    return fail;
}
