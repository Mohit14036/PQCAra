/* ML-KEM (FIPS 203) on the CVA6 co-processor, with the API of mlkem.h.
 *
 * The control flow is the same as mlkem.c; every polynomial, sampling,
 * hashing and packing step is a co-processor instruction instead:
 *
 *   C (mlkem.c)                    co-processor
 *   sha3_256/512, shake            KINIT, KABSORB, KSQUEEZE
 *   sample_ntt                     GENA
 *   prf + cbd                      NOISE
 *   ntt, invntt, basemul_acc       NTT, INTT, BASEMUL
 *   poly_add, poly_sub             PADD, PSUB
 *   decode/encode (+(de)compress)  PLOAD, PSTORE
 *
 * The CPU only builds small input buffers, runs the encapsulation key check,
 * the sk hash check, and the constant-time compare/select of Decaps. Each KEM
 * operation queues its whole instruction stream and waits once (PSYNC) at the
 * end; intermediate values (g = G(...), the message m' in Decaps, ...) stay in
 * memory or in poly slots and are never read by the CPU.
 *
 * Coherency (see mlkem_cop.h), per cache line instead of whole-cache flushes:
 * cop_publish() once before the co-processor reads data the CPU wrote, and
 * cop_sync() + cop_acquire(range) for each buffer the CPU reads afterwards
 * (the outputs and the few intermediate values the CPU needs).
 * PLOAD/PSTORE need 8-byte aligned addresses, so unaligned caller buffers are
 * staged through aligned copies.
 *
 * Not reentrant (static staging buffers), as fits a single bare-metal hart.
 */
#include "mlkem.h"
#include "mlkem_cop.h"
#include <string.h>
/* Bare metal (riscv64-unknown-elf): no OS random source, only the _derand API. */
#if !defined(MLKEM_NO_OS_RNG) && !defined(__linux__)
#define MLKEM_NO_OS_RNG
#endif
#ifndef MLKEM_NO_OS_RNG
#include <sys/random.h>
#endif

#define K MLKEM_K
#define Q MLKEM_Q
#define DU MLKEM_DU
#define DV MLKEM_DV
/* 16 = D-cache line: keeps co-processor buffers off lines the CPU uses. */
#define ALIGNED __attribute__((aligned(16)))

/* ------------------------------------------------------- poly slot map */
/* KeyGen */
#define KG_S   0              /* s_hat[0..K-1]               */
#define KG_E   (K)            /* e_hat[0..K-1]               */
#define KG_T   (2 * K)        /* t_hat[0..K-1]               */
#define KG_A   (3 * K)        /* matrix entries: slots 3K and 3K+1 in turn, */
                               /* so GENA of the next entry overlaps BASEMUL */
/* K-PKE.Encrypt (also the re-encryption in Decaps) */
#define EN_T   0              /* t_hat[0..K-1] from ek       */
#define EN_Y   (K)            /* y_hat[0..K-1]               */
#define EN_E1  (2 * K)        /* e1[0..K-1]                  */
#define EN_E2  (3 * K)        /* e2                          */
#define EN_A   (3 * K + 1)    /* matrix entries, with EN_A2  */
#define EN_U   (3 * K + 2)    /* u[0..K-1]                   */
#define EN_V   (4 * K + 2)    /* v                           */
#define EN_MU  (4 * K + 3)    /* mu = Decompress_1(m)        */
/* K-PKE.Decrypt: after the Encrypt slots so Decaps can queue both */
#define DE_V   (4 * K + 4)    /* v from ct                   */
#define DE_W   (4 * K + 5)    /* w = s^T u, then v - w       */
#define DE_U   (4 * K + 6)    /* u_i from ct, NTT            */
#define DE_S   (4 * K + 7)    /* s_hat_i from dk             */
#define EN_A2  (4 * K + 8)    /* second matrix slot of Encrypt */
#define DE_U2  (4 * K + 9)    /* second u / s slots of Decrypt: loading the */
#define DE_S2  (4 * K + 10)   /* next pair overlaps NTT/BASEMUL of this one */
_Static_assert(DE_S < 32, "poly slots exhausted");

/* ------------------------------------------------- aligned staging buffers */
static uint8_t pk_stage[MLKEM_PK_BYTES] ALIGNED;
static uint8_t sk_stage[MLKEM_SK_BYTES] ALIGNED;
static uint8_t ct_stage[MLKEM_CT_BYTES] ALIGNED;
static uint8_t ct2[MLKEM_CT_BYTES] ALIGNED;   /* re-encryption in Decaps */

static int is_aligned(const void *p) { return ((uintptr_t)p & 7) == 0; }

/* An aligned pointer with the same contents as in (copies if needed). */
static const uint8_t *stage_in(const uint8_t *in, uint8_t *stage, size_t n) {
    if (is_aligned(in)) return in;
    memcpy(stage, in, n);
    return stage;
}

/* Status bits returned by PSYNC (mlkem_cop_pkg). */
#define ST_ERROR (1u << 1)   /* AXI error */
#define ST_RANGE (1u << 2)   /* a PLOAD d=12 since the last PSYNC saw a value >= q */

/* Wait for the co-processor; returns the status word. Its writes are visible
 * to the CPU after cop_acquire(). */
static uint64_t finish(void) { return cop_sync(); }

/* ---------------------------------------------------------------- hashes */
static void hash(unsigned mode, uint8_t *out, size_t outlen, const uint8_t *in, size_t len) {
    cop_publish(in, len);
    cop_hash(mode, out, (uint32_t)outlen, in, (uint32_t)len);
    finish();
    cop_acquire(out, outlen);
}
void sha3_256(uint8_t o[32], const uint8_t *i, size_t l) { hash(COP_SHA3_256, o, 32, i, l); }
void sha3_512(uint8_t o[64], const uint8_t *i, size_t l) { hash(COP_SHA3_512, o, 64, i, l); }
void shake128(uint8_t *o, size_t ol, const uint8_t *i, size_t l) { hash(COP_SHAKE128, o, ol, i, l); }
void shake256(uint8_t *o, size_t ol, const uint8_t *i, size_t l) { hash(COP_SHAKE256, o, ol, i, l); }

/* ----------------------------------------------------------------- K-PKE */

/* Queue K-PKE.Encrypt (Algorithm 14): ct <- Encrypt(ek, m, r).
 * ct, ek and m must be 8-byte aligned; r any address. Nothing is waited for. */
static void pke_encrypt_queue(uint8_t *ct, const uint8_t *ek, const uint8_t *m, const uint8_t *r) {
    const uint8_t *rho = ek + 384 * K;
    unsigned nonce = 0;
    for (int j = 0; j < K; j++) cop_load(EN_T + j, ek + 384 * j, 12, 0);
    for (int j = 0; j < K; j++) { cop_noise(EN_Y + j, r, nonce++, MLKEM_ETA1); cop_ntt(EN_Y + j); }
    for (int i = 0; i < K; i++) cop_noise(EN_E1 + i, r, nonce++, MLKEM_ETA2);
    cop_noise(EN_E2, r, nonce++, MLKEM_ETA2);
    for (int i = 0; i < K; i++) {                         /* u = NTT^-1(A^T y) + e1 */
        for (int j = 0; j < K; j++) {
            unsigned a = ((i * K + j) & 1) ? EN_A2 : EN_A;
            cop_gena(a, rho, i, j);                       /* A[j][i] */
            cop_basemul(EN_U + i, a, EN_Y + j, j > 0);
        }
        cop_intt(EN_U + i);
        cop_add(EN_U + i, EN_U + i, EN_E1 + i);
    }
    for (int j = 0; j < K; j++) cop_basemul(EN_V, EN_T + j, EN_Y + j, j > 0); /* v = NTT^-1(t^T y) */
    cop_intt(EN_V);
    cop_add(EN_V, EN_V, EN_E2);
    cop_load(EN_MU, m, 1, 1);                             /* mu = Decompress_1(ByteDecode_1(m)) */
    cop_add(EN_V, EN_V, EN_MU);
    for (int i = 0; i < K; i++) cop_store(ct + 32 * DU * i, EN_U + i, DU, 1);
    cop_store(ct + 32 * DU * K, EN_V, DV, 1);
}

/* Queue K-PKE.Decrypt (Algorithm 15): 32 bytes at m <- Decrypt(dk, ct).
 * All pointers 8-byte aligned. */
static void pke_decrypt_queue(uint8_t *m, const uint8_t *ct, const uint8_t *dk) {
    cop_load(DE_V, ct + 32 * DU * K, DV, 1);
    for (int i = 0; i < K; i++) {                         /* w = s^T NTT(u) */
        unsigned u = (i & 1) ? DE_U2 : DE_U, s = (i & 1) ? DE_S2 : DE_S;
        cop_load(u, ct + 32 * DU * i, DU, 1);
        cop_ntt(u);
        cop_load(s, dk + 384 * i, 12, 0);
        cop_basemul(DE_W, s, u, i > 0);
    }
    cop_intt(DE_W);
    cop_sub(DE_W, DE_V, DE_W);                            /* v - NTT^-1(w) */
    cop_store(m, DE_W, 1, 1);                             /* ByteEncode_1(Compress_1(.)) */
}

/* ------------------------------------------------------------------- KEM */
void mlkem_keygen_derand(uint8_t *pk, uint8_t *sk, const uint8_t d[32], const uint8_t z[32]) {
    uint8_t in[48] ALIGNED, g[64] ALIGNED;
    uint8_t *pkw = is_aligned(pk) ? pk : pk_stage;
    uint8_t *skw = is_aligned(sk) ? sk : sk_stage;
    uint8_t *sk_ek = skw + 384 * K;                       /* sk = dk || ek || H(ek) || z */
    const uint8_t *rho = g, *sigma = g + 32;

    memcpy(in, d, 32); in[32] = K;
    memcpy(skw + MLKEM_SK_BYTES - 32, z, 32);
    cop_publish(in, 33);
    cop_hash(COP_SHA3_512, g, 64, in, 33);               /* (rho, sigma) = G(d || k) */
    /* rho is also needed at the end of ek, in pk and in the copy inside sk:
     * squeeze it there directly (same G input, first 32 output bytes). */
    cop_hash(COP_SHA3_512, pkw + 384 * K, 32, in, 33);
    cop_hash(COP_SHA3_512, sk_ek + 384 * K, 32, in, 33);
    for (int i = 0; i < K; i++) { cop_noise(KG_S + i, sigma, i, MLKEM_ETA1); cop_ntt(KG_S + i); }
    for (int i = 0; i < K; i++) { cop_noise(KG_E + i, sigma, K + i, MLKEM_ETA1); cop_ntt(KG_E + i); }
    for (int i = 0; i < K; i++) {                         /* t = A s + e */
        for (int j = 0; j < K; j++) {
            unsigned a = KG_A + ((i * K + j) & 1);
            cop_gena(a, rho, j, i);                       /* A[i][j] */
            cop_basemul(KG_T + i, a, KG_S + j, j > 0);
        }
        cop_add(KG_T + i, KG_T + i, KG_E + i);
    }
    /* Stores after the matrix loop, so that they do not hold up the queue
     * between the GENAs (the LSU and Keccak share the AXI port). */
    for (int i = 0; i < K; i++) {
        cop_store(pkw + 384 * i, KG_T + i, 12, 0);        /* ek = ByteEncode_12(t) || rho */
        cop_store(sk_ek + 384 * i, KG_T + i, 12, 0);
        cop_store(skw + 384 * i, KG_S + i, 12, 0);        /* dk = ByteEncode_12(s) */
    }
    cop_hash(COP_SHA3_256, sk_ek + MLKEM_PK_BYTES, 32, pkw, MLKEM_PK_BYTES); /* H(ek) */
    finish();
    cop_acquire(pkw, MLKEM_PK_BYTES);
    cop_acquire(skw, MLKEM_SK_BYTES - 32);

    if (pkw != pk) memcpy(pk, pkw, MLKEM_PK_BYTES);
    if (skw != sk) memcpy(sk, skw, MLKEM_SK_BYTES);
}

int mlkem_encaps_derand(uint8_t *ct, uint8_t *ss, const uint8_t *pk, const uint8_t m[32]) {
    uint8_t in[64] ALIGNED, g[64] ALIGNED;
    uint8_t *ctw = is_aligned(ct) ? ct : ct_stage;
    pk = stage_in(pk, pk_stage, MLKEM_PK_BYTES);

    memcpy(in, m, 32);
    cop_publish(in, 32);                                   /* also covers pk and a staged copy */
    cop_hash(COP_SHA3_256, in + 32, 32, pk, MLKEM_PK_BYTES); /* in = m || H(ek) */
    cop_hash(COP_SHA3_512, g, 64, in, 64);                 /* (K, r) = G(m || H(ek)) */
    pke_encrypt_queue(ctw, pk, in, g + 32);
    /* Encapsulation key check (FIPS 203 7.2): the PLOAD d=12 of t_hat inside
     * the encryption flags any coefficient >= q. ct and ss are then not
     * produced (ct may hold garbage). */
    if (finish() & (ST_ERROR | ST_RANGE)) return -1;
    cop_acquire(g, 32);
    cop_acquire(ctw, MLKEM_CT_BYTES);

    memcpy(ss, g, 32);
    if (ctw != ct) memcpy(ct, ctw, MLKEM_CT_BYTES);
    return 0;
}

int mlkem_decaps(uint8_t *ss, const uint8_t *ct, const uint8_t *sk) {
    uint8_t in[64] ALIGNED, g[64] ALIGNED, kbar[32] ALIGNED, hh[32] ALIGNED;
    sk = stage_in(sk, sk_stage, MLKEM_SK_BYTES);
    ct = stage_in(ct, ct_stage, MLKEM_CT_BYTES);
    const uint8_t *dk = sk, *ek = sk + 384 * K, *h = ek + MLKEM_PK_BYTES, *z = h + 32;

    memcpy(in + 32, h, 32);
    cop_publish(in + 32, 32);                               /* also covers staged sk / ct */
    cop_hash(COP_SHA3_256, hh, 32, ek, MLKEM_PK_BYTES);     /* sk integrity check, below */
    pke_decrypt_queue(in, ct, dk);                          /* in = m' || h */
    cop_hash(COP_SHA3_512, g, 64, in, 64);                  /* (K', r') = G(m' || h) */
    cop_kinit(COP_SHAKE256);                                /* K_bar = J(z || c) */
    cop_kabsorb(z, 32);
    cop_kabsorb(ct, MLKEM_CT_BYTES);
    cop_ksqueeze(kbar, 32);
    pke_encrypt_queue(ct2, ek, in, g + 32);                 /* c' = Encrypt(ek, m', r') */
    if (finish() & ST_ERROR) return -1;
    cop_acquire(hh, 32);
    cop_acquire(g, 32);
    cop_acquire(kbar, 32);
    cop_acquire(ct2, MLKEM_CT_BYTES);

    uint8_t bad = 0;
    for (int i = 0; i < 32; i++) bad |= hh[i] ^ h[i];
    if (bad) return -1;

    /* Constant-time compare (8 bytes at a time: ct is staged aligned) and select. */
    uint64_t d64 = 0;
    for (int i = 0; i < MLKEM_CT_BYTES / 8; i++)
        d64 |= ((const uint64_t *)ct)[i] ^ ((const uint64_t *)ct2)[i];
    uint8_t diff = (uint8_t)(((d64 | (0 - d64)) >> 63) & 1);     /* 1 if differ */
    uint8_t mask = (uint8_t)(0 - diff);                             /* 0xff if differ */
    for (int i = 0; i < 32; i++) ss[i] = (g[i] & ~mask) | (kbar[i] & mask);
    return 0;
}

#ifndef MLKEM_NO_OS_RNG
static int rnd(uint8_t *b, size_t n) {
    while (n) { ssize_t r = getrandom(b, n, 0); if (r <= 0) return -1; b += r; n -= (size_t)r; }
    return 0;
}
int mlkem_keygen(uint8_t *pk, uint8_t *sk) {
    uint8_t r[64]; if (rnd(r, 64)) return -1;
    mlkem_keygen_derand(pk, sk, r, r + 32); return 0;
}
int mlkem_encaps(uint8_t *ct, uint8_t *ss, const uint8_t *pk) {
    uint8_t m[32]; if (rnd(m, 32)) return -1;
    return mlkem_encaps_derand(ct, ss, pk, m);
}
#endif /* MLKEM_NO_OS_RNG */
