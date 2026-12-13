/* Reference functions for the unit testbenches, taken from mlkem.c (included
 * with its public names renamed) and exported with C linkage. */
#define MLKEM_NO_OS_RNG
#define sha3_256            tbref_sha3_256
#define sha3_512            tbref_sha3_512
#define shake128            tbref_shake128
#define shake256            tbref_shake256
#define mlkem_keygen_derand tbref_keygen_derand
#define mlkem_encaps_derand tbref_encaps_derand
#define mlkem_decaps        tbref_decaps
#include "mlkem.c"

/* A[i][j] as gen_matrix() builds it: sample_ntt(rho, j, i). */
void ref_gena(uint16_t out[256], const uint8_t rho[32], uint8_t j, uint8_t i) {
    poly p; sample_ntt(&p, rho, j, i); memcpy(out, p.c, sizeof p.c);
}
void ref_noise(uint16_t out[256], const uint8_t sigma[32], uint8_t nonce, int eta) {
    uint8_t buf[64 * 3]; poly p;
    prf(buf, eta, sigma, nonce); cbd(&p, buf, eta); memcpy(out, p.c, sizeof p.c);
}
/* mode: 0 SHA3-256, 1 SHA3-512, 2 SHAKE128, 3 SHAKE256 */
void ref_hash(int mode, uint8_t *out, size_t outlen, const uint8_t *in, size_t len) {
    static const unsigned rate[4] = {136, 72, 168, 136};
    static const uint8_t ds[4] = {0x06, 0x06, 0x1f, 0x1f};
    hash_oneshot(rate[mode], ds[mode], out, outlen, in, len);
}
