/* Portable ML-KEM (FIPS 203) reference implementation.
 * Parameter set chosen at compile time: -DMLKEM_K=2 (512), 3 (768, default), 4 (1024). */
#ifndef MLKEM_H
#define MLKEM_H
#include <stddef.h>
#include <stdint.h>

#ifndef MLKEM_K
#define MLKEM_K 3
#endif

#define MLKEM_N 256
#define MLKEM_Q 3329
#define MLKEM_ETA1 (MLKEM_K == 2 ? 3 : 2)
#define MLKEM_ETA2 2
#define MLKEM_DU (MLKEM_K == 4 ? 11 : 10)
#define MLKEM_DV (MLKEM_K == 4 ? 5 : 4)

#define MLKEM_PK_BYTES (384 * MLKEM_K + 32)
#define MLKEM_SK_BYTES (768 * MLKEM_K + 96)
#define MLKEM_CT_BYTES (32 * (MLKEM_DU * MLKEM_K + MLKEM_DV))
#define MLKEM_SS_BYTES 32

/* Deterministic variants (for known-answer tests): d and z are 32 bytes each. */
void mlkem_keygen_derand(uint8_t *pk, uint8_t *sk, const uint8_t d[32], const uint8_t z[32]);
int  mlkem_encaps_derand(uint8_t *ct, uint8_t *ss, const uint8_t *pk, const uint8_t m[32]);

/* Randomised API using the OS CSPRNG. Return 0 on success, -1 on failure. */
int mlkem_keygen(uint8_t *pk, uint8_t *sk);
int mlkem_encaps(uint8_t *ct, uint8_t *ss, const uint8_t *pk);
/* Fails (-1) only on malformed sk; a bad ciphertext yields a pseudorandom key (implicit rejection). */
int mlkem_decaps(uint8_t *ss, const uint8_t *ct, const uint8_t *sk);

/* Exposed for testing. */
void sha3_256(uint8_t out[32], const uint8_t *in, size_t len);
void sha3_512(uint8_t out[64], const uint8_t *in, size_t len);
void shake128(uint8_t *out, size_t outlen, const uint8_t *in, size_t len);
void shake256(uint8_t *out, size_t outlen, const uint8_t *in, size_t len);
#endif
