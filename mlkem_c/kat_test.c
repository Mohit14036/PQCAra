/* Checks the implementation against the NIST-style KAT files (ML-KEM-768).
 * Usage: kat_test <kat_vec_N.txt>...   Each field is hex with byte 0 last. */
#include "mlkem.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static size_t load(const char *path, const char *key, uint8_t *out, size_t max) {
    FILE *f = fopen(path, "r"); static char line[16384]; size_t n = 0;
    if (!f) return 0;
    while (fgets(line, sizeof line, f)) {
        char *sp = strchr(line, ' ');
        if (!sp || (size_t)(sp - line) != strlen(key) || strncmp(line, key, sp - line)) continue;
        size_t len = strcspn(sp + 1, "\r\n");
        n = len / 2;
        if (n > max) { n = 0; break; }
        for (size_t i = 0; i < n; i++) {         /* reverse byte order while parsing */
            char h[3] = { sp[1 + 2 * i], sp[2 + 2 * i], 0 };
            out[n - 1 - i] = (uint8_t)strtoul(h, NULL, 16);
        }
        break;
    }
    fclose(f); return n;
}

int main(int argc, char **argv) {
    int pass = 0, total = 0;
    static uint8_t coins[64], m[32], pk[4096], sk[8192], ct[4096], ss[32], ssdec[32], ctbad[4096], ssbad[32];
    static uint8_t pk2[MLKEM_PK_BYTES], sk2[MLKEM_SK_BYTES], ct2[MLKEM_CT_BYTES], s1[32], s2[32], s3[32];
    for (int a = 1; a < argc; a++, total++) {
        int ok = load(argv[a], "COINS", coins, 64) == 64 && load(argv[a], "M", m, 32) == 32 &&
                 load(argv[a], "PK", pk, sizeof pk) == MLKEM_PK_BYTES &&
                 load(argv[a], "SK", sk, sizeof sk) == MLKEM_SK_BYTES &&
                 load(argv[a], "CT", ct, sizeof ct) == MLKEM_CT_BYTES &&
                 load(argv[a], "SS", ss, 32) == 32 && load(argv[a], "SSDEC", ssdec, 32) == 32 &&
                 load(argv[a], "CTBAD", ctbad, sizeof ctbad) == MLKEM_CT_BYTES &&
                 load(argv[a], "SSBAD", ssbad, 32) == 32;
        if (!ok) { printf("%s: cannot parse (wrong parameter set?)\n", argv[a]); continue; }
        mlkem_keygen_derand(pk2, sk2, coins, coins + 32);
        int r = mlkem_encaps_derand(ct2, s1, pk, m);
        mlkem_decaps(s2, ct, sk);
        mlkem_decaps(s3, ctbad, sk);
        int good = !memcmp(pk, pk2, sizeof pk2) && !memcmp(sk, sk2, sizeof sk2) && !r &&
                   !memcmp(ct, ct2, sizeof ct2) && !memcmp(ss, s1, 32) && !memcmp(ssdec, s2, 32) &&
                   !memcmp(ssbad, s3, 32);
        if (!good) printf("%s: MISMATCH (pk %d sk %d ct %d ss %d dec %d bad %d)\n", argv[a],
            !memcmp(pk, pk2, sizeof pk2), !memcmp(sk, sk2, sizeof sk2), !memcmp(ct, ct2, sizeof ct2),
            !memcmp(ss, s1, 32), !memcmp(ssdec, s2, 32), !memcmp(ssbad, s3, 32));
        pass += good;
    }
    printf("KAT: %d / %d pass\n", pass, total);
    return pass != total;
}
