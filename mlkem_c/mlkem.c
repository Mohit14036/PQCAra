/* ML-KEM (FIPS 203) in portable C. Clarity-first: polynomial coefficients are
 * kept in [0,q) and reduced with % by the constant q. */
#include "mlkem.h"
#include <string.h>
#ifndef MLKEM_NO_OS_RNG
#include <sys/random.h>
#endif

#define K MLKEM_K
#define Q MLKEM_Q
#define N MLKEM_N

/* -DMLKEM_NOINLINE keeps the hot functions as separate symbols so a cycle trace
 * can be attributed to them by program counter. Off by default. */
#ifdef MLKEM_NOINLINE
#define HOT __attribute__((noinline))
#else
#define HOT
#endif

/* ------------------------------------------------------------- Profiling
 * With -DMLKEM_PROFILE every hot function charges its own cycles (excluding
 * callees) to a bucket. Used on RISC-V cores to find what to accelerate. */
#ifdef MLKEM_PROFILE
enum { P_TOP, P_KECCAK, P_SPONGE, P_SAMPLE, P_CBD, P_NTT, P_INVNTT, P_BASEMUL,
       P_ENCODE, P_DECODE, P_PKE, P_N };
uint64_t mlkem_prof_cyc[P_N], mlkem_prof_calls[P_N];
static int prof_cur, prof_stack[16], prof_sp;
static uint64_t prof_last;
static inline uint64_t prof_now(void) { uint64_t c; __asm__ volatile("csrr %0, cycle" : "=r"(c)); return c; }
void mlkem_prof_reset(void) {
    for (int i = 0; i < P_N; i++) mlkem_prof_cyc[i] = mlkem_prof_calls[i] = 0;
    prof_cur = prof_sp = 0; prof_last = prof_now();
}
#define PROF_ENTER(id) do { uint64_t n_ = prof_now(); mlkem_prof_cyc[prof_cur] += n_ - prof_last; \
    prof_stack[prof_sp++] = prof_cur; prof_cur = (id); mlkem_prof_calls[id]++; prof_last = prof_now(); } while (0)
#define PROF_LEAVE() do { uint64_t n_ = prof_now(); mlkem_prof_cyc[prof_cur] += n_ - prof_last; \
    prof_cur = prof_stack[--prof_sp]; prof_last = prof_now(); } while (0)
#else
#define PROF_ENTER(id) ((void)0)
#define PROF_LEAVE() ((void)0)
#endif

/* ---------------------------------------------------------------- Keccak */
typedef struct { uint64_t s[25]; unsigned pos, rate; } keccak_t;

static const uint64_t RC[24] = {
 0x0000000000000001ULL,0x0000000000008082ULL,0x800000000000808aULL,0x8000000080008000ULL,
 0x000000000000808bULL,0x0000000080000001ULL,0x8000000080008081ULL,0x8000000000008009ULL,
 0x000000000000008aULL,0x0000000000000088ULL,0x0000000080008009ULL,0x000000008000000aULL,
 0x000000008000808bULL,0x800000000000008bULL,0x8000000000008089ULL,0x8000000000008003ULL,
 0x8000000000008002ULL,0x8000000000000080ULL,0x000000000000800aULL,0x800000008000000aULL,
 0x8000000080008081ULL,0x8000000000008080ULL,0x0000000080000001ULL,0x8000000080008008ULL};
static const int ROTC[24] = {1,3,6,10,15,21,28,36,45,55,2,14,27,41,56,8,25,43,62,18,39,61,20,44};
static const int PILN[24] = {10,7,11,17,18,3,5,16,8,21,24,4,15,23,19,13,12,2,20,14,22,9,6,1};

static uint64_t rol64(uint64_t x, int n) { return (x << n) | (x >> (64 - n)); }

HOT static void keccak_f1600(uint64_t s[25]) {
    PROF_ENTER(P_KECCAK);
    uint64_t bc[5], t;
    for (int r = 0; r < 24; r++) {
        for (int i = 0; i < 5; i++) bc[i] = s[i] ^ s[i+5] ^ s[i+10] ^ s[i+15] ^ s[i+20];
        for (int i = 0; i < 5; i++) {
            t = bc[(i + 4) % 5] ^ rol64(bc[(i + 1) % 5], 1);
            for (int j = 0; j < 25; j += 5) s[j + i] ^= t;
        }
        t = s[1];
        for (int i = 0; i < 24; i++) {
            int j = PILN[i];
            bc[0] = s[j];
            s[j] = rol64(t, ROTC[i]);
            t = bc[0];
        }
        for (int j = 0; j < 25; j += 5) {
            for (int i = 0; i < 5; i++) bc[i] = s[j + i];
            for (int i = 0; i < 5; i++) s[j + i] ^= (~bc[(i + 1) % 5]) & bc[(i + 2) % 5];
        }
        s[0] ^= RC[r];
    }
    PROF_LEAVE();
}

static void kec_init(keccak_t *k, unsigned rate) { memset(k, 0, sizeof *k); k->rate = rate; }

HOT static void kec_absorb(keccak_t *k, const uint8_t *in, size_t len) {
    PROF_ENTER(P_SPONGE);
    for (size_t i = 0; i < len; i++) {
        k->s[k->pos >> 3] ^= (uint64_t)in[i] << (8 * (k->pos & 7));
        if (++k->pos == k->rate) { keccak_f1600(k->s); k->pos = 0; }
    }
    PROF_LEAVE();
}

/* ds = domain/padding byte: 0x06 for SHA3, 0x1f for SHAKE. */
HOT static void kec_finalize(keccak_t *k, uint8_t ds) {
    PROF_ENTER(P_SPONGE);
    k->s[k->pos >> 3] ^= (uint64_t)ds << (8 * (k->pos & 7));
    k->s[(k->rate - 1) >> 3] ^= 0x80ULL << (8 * ((k->rate - 1) & 7));
    keccak_f1600(k->s);
    k->pos = 0;
    PROF_LEAVE();
}

HOT static void kec_squeeze(keccak_t *k, uint8_t *out, size_t len) {
    PROF_ENTER(P_SPONGE);
    for (size_t i = 0; i < len; i++) {
        if (k->pos == k->rate) { keccak_f1600(k->s); k->pos = 0; }
        out[i] = (uint8_t)(k->s[k->pos >> 3] >> (8 * (k->pos & 7)));
        k->pos++;
    }
    PROF_LEAVE();
}

static void hash_oneshot(unsigned rate, uint8_t ds, uint8_t *out, size_t outlen,
                         const uint8_t *in, size_t len) {
    keccak_t k; kec_init(&k, rate); kec_absorb(&k, in, len); kec_finalize(&k, ds);
    kec_squeeze(&k, out, outlen);
}
void sha3_256(uint8_t o[32], const uint8_t *i, size_t l) { hash_oneshot(136, 0x06, o, 32, i, l); }
void sha3_512(uint8_t o[64], const uint8_t *i, size_t l) { hash_oneshot(72, 0x06, o, 64, i, l); }
void shake128(uint8_t *o, size_t ol, const uint8_t *i, size_t l) { hash_oneshot(168, 0x1f, o, ol, i, l); }
void shake256(uint8_t *o, size_t ol, const uint8_t *i, size_t l) { hash_oneshot(136, 0x1f, o, ol, i, l); }

/* ------------------------------------------------------------ Polynomials */
typedef struct { uint16_t c[N]; } poly;

static uint16_t Z[128];   /* zeta^brv7(i)            (NTT twiddles)        */
static uint16_t Z2[128];  /* zeta^(2*brv7(i)+1)      (base-case multiply)  */
static int tables_ready;

static uint16_t powq(uint32_t b, unsigned e) {
    uint32_t r = 1;
    while (e) { if (e & 1) r = r * b % Q; b = b * b % Q; e >>= 1; }
    return (uint16_t)r;
}

/* Idempotent; concurrent first calls write identical values. */
static void init_tables(void) {
    if (tables_ready) return;
    for (unsigned i = 0; i < 128; i++) {
        unsigned r = 0;
        for (int b = 0; b < 7; b++) r |= ((i >> b) & 1u) << (6 - b);
        Z[i] = powq(17, r);
        Z2[i] = powq(17, 2 * r + 1);
    }
    tables_ready = 1;
}

static void poly_add(poly *r, const poly *a, const poly *b) {
    for (int i = 0; i < N; i++) r->c[i] = (a->c[i] + b->c[i]) % Q;
}
static void poly_sub(poly *r, const poly *a, const poly *b) {
    for (int i = 0; i < N; i++) r->c[i] = (a->c[i] + Q - b->c[i]) % Q;
}

/* FIPS 203 Algorithm 9 */
HOT static void ntt(poly *p) {
    PROF_ENTER(P_NTT);
    unsigned k = 1;
    for (int len = 128; len >= 2; len >>= 1)
        for (int st = 0; st < N; st += 2 * len) {
            uint32_t z = Z[k++];
            for (int j = st; j < st + len; j++) {
                uint16_t t = z * p->c[j + len] % Q;
                p->c[j + len] = (p->c[j] + Q - t) % Q;
                p->c[j] = (p->c[j] + t) % Q;
            }
        }
    PROF_LEAVE();
}

/* FIPS 203 Algorithm 10 */
HOT static void invntt(poly *p) {
    PROF_ENTER(P_INVNTT);
    unsigned k = 127;
    for (int len = 2; len <= 128; len <<= 1)
        for (int st = 0; st < N; st += 2 * len) {
            uint32_t z = Z[k--];
            for (int j = st; j < st + len; j++) {
                uint16_t t = p->c[j];
                p->c[j] = (t + p->c[j + len]) % Q;
                p->c[j + len] = z * ((p->c[j + len] + Q - t) % Q) % Q;
            }
        }
    for (int i = 0; i < N; i++) p->c[i] = p->c[i] * 3303u % Q;  /* 128^-1 mod q */
    PROF_LEAVE();
}

/* r += a*b in the NTT domain (Algorithms 11, 12) */
HOT static void basemul_acc(poly *r, const poly *a, const poly *b) {
    PROF_ENTER(P_BASEMUL);
    for (int i = 0; i < 128; i++) {
        uint32_t a0 = a->c[2*i], a1 = a->c[2*i+1], b0 = b->c[2*i], b1 = b->c[2*i+1];
        uint32_t c0 = (a0 * b0 + (a1 * b1 % Q) * Z2[i]) % Q;
        uint32_t c1 = (a0 * b1 + a1 * b0) % Q;
        r->c[2*i]   = (r->c[2*i]   + c0) % Q;
        r->c[2*i+1] = (r->c[2*i+1] + c1) % Q;
    }
    PROF_LEAVE();
}

/* Algorithm 8: centred binomial sampling, buf has 64*eta bytes. */
HOT static void cbd(poly *f, const uint8_t *buf, int eta) {
    PROF_ENTER(P_CBD);
    for (int i = 0; i < N; i++) {
        int x = 0, y = 0, base = 2 * i * eta;
        for (int j = 0; j < eta; j++) {
            x += (buf[(base + j) >> 3] >> ((base + j) & 7)) & 1;
            y += (buf[(base + eta + j) >> 3] >> ((base + eta + j) & 7)) & 1;
        }
        f->c[i] = (x - y + Q) % Q;
    }
    PROF_LEAVE();
}

HOT static void prf(uint8_t *out, int eta, const uint8_t s[32], uint8_t b) {
    uint8_t in[33]; memcpy(in, s, 32); in[32] = b;
    shake256(out, 64 * eta, in, 33);
}

/* Algorithm 7: rejection-sample a uniform NTT-domain polynomial. */
HOT static void sample_ntt(poly *a, const uint8_t rho[32], uint8_t j, uint8_t i) {
    PROF_ENTER(P_SAMPLE);
    uint8_t in[34], b[3]; keccak_t k;
    memcpy(in, rho, 32); in[32] = j; in[33] = i;
    kec_init(&k, 168); kec_absorb(&k, in, 34); kec_finalize(&k, 0x1f);
    int n = 0;
    while (n < N) {
        kec_squeeze(&k, b, 3);
        unsigned d1 = b[0] + 256u * (b[1] & 15), d2 = (b[1] >> 4) + 16u * b[2];
        if (d1 < Q) a->c[n++] = d1;
        if (d2 < Q && n < N) a->c[n++] = d2;
    }
    PROF_LEAVE();
}

/* ByteEncode_d / ByteDecode_d (Algorithms 5, 6). Decode_12 does not reduce. */
HOT static void encode(uint8_t *out, const poly *f, int d) {
    PROF_ENTER(P_ENCODE);
    uint32_t acc = 0; int bits = 0; size_t o = 0;
    for (int i = 0; i < N; i++) {
        acc |= (uint32_t)f->c[i] << bits; bits += d;
        while (bits >= 8) { out[o++] = acc & 255; acc >>= 8; bits -= 8; }
    }
    PROF_LEAVE();
}
HOT static void decode(poly *f, const uint8_t *in, int d) {
    PROF_ENTER(P_DECODE);
    uint32_t acc = 0; int bits = 0; size_t o = 0;
    for (int i = 0; i < N; i++) {
        while (bits < d) { acc |= (uint32_t)in[o++] << bits; bits += 8; }
        f->c[i] = acc & ((1u << d) - 1); acc >>= d; bits -= d;
    }
    PROF_LEAVE();
}

static uint16_t compress(uint16_t x, int d) { return (uint16_t)((((uint32_t)x << d) + Q / 2) / Q) & ((1u << d) - 1); }
static uint16_t decompress(uint16_t y, int d) { return (uint16_t)(((uint32_t)y * Q + (1u << (d - 1))) >> d); }

/* ---------------------------------------------------------------- K-PKE */
HOT static void gen_matrix(poly A[K][K], const uint8_t rho[32]) {
    for (int i = 0; i < K; i++)
        for (int j = 0; j < K; j++) sample_ntt(&A[i][j], rho, (uint8_t)j, (uint8_t)i);
}

HOT static void pke_keygen(uint8_t *ek, uint8_t *dk, const uint8_t d[32]) {
    PROF_ENTER(P_PKE);
    uint8_t in[33], g[64], buf[64 * 3];
    poly A[K][K], s[K], e[K], t[K];
    uint8_t nonce = 0;
    memcpy(in, d, 32); in[32] = K;
    sha3_512(g, in, 33);
    const uint8_t *rho = g, *sigma = g + 32;
    gen_matrix(A, rho);
    for (int i = 0; i < K; i++) { prf(buf, MLKEM_ETA1, sigma, nonce++); cbd(&s[i], buf, MLKEM_ETA1); ntt(&s[i]); }
    for (int i = 0; i < K; i++) { prf(buf, MLKEM_ETA1, sigma, nonce++); cbd(&e[i], buf, MLKEM_ETA1); ntt(&e[i]); }
    for (int i = 0; i < K; i++) {
        memset(&t[i], 0, sizeof t[i]);
        for (int j = 0; j < K; j++) basemul_acc(&t[i], &A[i][j], &s[j]);
        poly_add(&t[i], &t[i], &e[i]);
        encode(ek + 384 * i, &t[i], 12);
        encode(dk + 384 * i, &s[i], 12);
    }
    memcpy(ek + 384 * K, rho, 32);
    PROF_LEAVE();
}

/* Algorithm 14 */
HOT static void pke_encrypt(uint8_t *ct, const uint8_t *ek, const uint8_t m[32], const uint8_t r[32]) {
    PROF_ENTER(P_PKE);
    poly A[K][K], t[K], y[K], e1[K], u[K], e2, v, mu;
    uint8_t buf[64 * 3], nonce = 0;
    for (int i = 0; i < K; i++) decode(&t[i], ek + 384 * i, 12);
    gen_matrix(A, ek + 384 * K);
    for (int i = 0; i < K; i++) { prf(buf, MLKEM_ETA1, r, nonce++); cbd(&y[i], buf, MLKEM_ETA1); ntt(&y[i]); }
    for (int i = 0; i < K; i++) { prf(buf, MLKEM_ETA2, r, nonce++); cbd(&e1[i], buf, MLKEM_ETA2); }
    prf(buf, MLKEM_ETA2, r, nonce++); cbd(&e2, buf, MLKEM_ETA2);
    for (int i = 0; i < K; i++) {                    /* u = NTT^-1(A^T y) + e1 */
        memset(&u[i], 0, sizeof u[i]);
        for (int j = 0; j < K; j++) basemul_acc(&u[i], &A[j][i], &y[j]);
        invntt(&u[i]); poly_add(&u[i], &u[i], &e1[i]);
    }
    memset(&v, 0, sizeof v);                         /* v = NTT^-1(t^T y) + e2 + mu */
    for (int j = 0; j < K; j++) basemul_acc(&v, &t[j], &y[j]);
    invntt(&v); poly_add(&v, &v, &e2);
    decode(&mu, m, 1);
    for (int i = 0; i < N; i++) mu.c[i] = decompress(mu.c[i], 1);
    poly_add(&v, &v, &mu);
    for (int i = 0; i < K; i++) {
        poly c; for (int j = 0; j < N; j++) c.c[j] = compress(u[i].c[j], MLKEM_DU);
        encode(ct + 32 * MLKEM_DU * i, &c, MLKEM_DU);
    }
    poly c; for (int j = 0; j < N; j++) c.c[j] = compress(v.c[j], MLKEM_DV);
    encode(ct + 32 * MLKEM_DU * K, &c, MLKEM_DV);
    PROF_LEAVE();
}

/* Algorithm 15 */
HOT static void pke_decrypt(uint8_t m[32], const uint8_t *ct, const uint8_t *dk) {
    PROF_ENTER(P_PKE);
    poly u, s, w, v;
    decode(&v, ct + 32 * MLKEM_DU * K, MLKEM_DV);
    for (int i = 0; i < N; i++) v.c[i] = decompress(v.c[i], MLKEM_DV);
    memset(&w, 0, sizeof w);
    for (int i = 0; i < K; i++) {
        decode(&u, ct + 32 * MLKEM_DU * i, MLKEM_DU);
        for (int j = 0; j < N; j++) u.c[j] = decompress(u.c[j], MLKEM_DU);
        ntt(&u);
        decode(&s, dk + 384 * i, 12);
        basemul_acc(&w, &s, &u);
    }
    invntt(&w); poly_sub(&w, &v, &w);
    for (int i = 0; i < N; i++) w.c[i] = compress(w.c[i], 1);
    encode(m, &w, 1);
    PROF_LEAVE();
}

/* ------------------------------------------------------------------ KEM */
void mlkem_keygen_derand(uint8_t *pk, uint8_t *sk, const uint8_t d[32], const uint8_t z[32]) {
    init_tables();
    pke_keygen(pk, sk, d);                                   /* sk = dk_pke */
    memcpy(sk + 384 * K, pk, MLKEM_PK_BYTES);                /* | ek */
    sha3_256(sk + 384 * K + MLKEM_PK_BYTES, pk, MLKEM_PK_BYTES); /* | H(ek) */
    memcpy(sk + MLKEM_SK_BYTES - 32, z, 32);                 /* | z */
}

/* Encapsulation key check (FIPS 203 §7.2): every 12-bit coefficient must be < q. */
static int pk_valid(const uint8_t *pk) {
    poly p;
    for (int i = 0; i < K; i++) {
        decode(&p, pk + 384 * i, 12);
        for (int j = 0; j < N; j++) if (p.c[j] >= Q) return 0;
    }
    return 1;
}

int mlkem_encaps_derand(uint8_t *ct, uint8_t *ss, const uint8_t *pk, const uint8_t m[32]) {
    uint8_t in[64], g[64];
    init_tables();
    if (!pk_valid(pk)) return -1;
    memcpy(in, m, 32); sha3_256(in + 32, pk, MLKEM_PK_BYTES);
    sha3_512(g, in, 64);                                     /* g = K || r */
    pke_encrypt(ct, pk, m, g + 32);
    memcpy(ss, g, 32);
    return 0;
}

int mlkem_decaps(uint8_t *ss, const uint8_t *ct, const uint8_t *sk) {
    const uint8_t *dk = sk, *ek = sk + 384 * K, *h = ek + MLKEM_PK_BYTES, *z = h + 32;
    uint8_t m[32], in[64], g[64], ct2[MLKEM_CT_BYTES], jin[32 + MLKEM_CT_BYTES], kbar[32], hh[32];
    init_tables();
    sha3_256(hh, ek, MLKEM_PK_BYTES);                        /* sk integrity check */
    uint8_t bad = 0; for (int i = 0; i < 32; i++) bad |= hh[i] ^ h[i];
    if (bad) return -1;
    pke_decrypt(m, ct, dk);
    memcpy(in, m, 32); memcpy(in + 32, h, 32);
    sha3_512(g, in, 64);
    memcpy(jin, z, 32); memcpy(jin + 32, ct, MLKEM_CT_BYTES);
    shake256(kbar, 32, jin, sizeof jin);                     /* implicit-rejection key */
    pke_encrypt(ct2, ek, m, g + 32);                         /* re-encrypt */
    uint8_t diff = 0;                                        /* constant-time compare/select */
    for (int i = 0; i < MLKEM_CT_BYTES; i++) diff |= ct[i] ^ ct2[i];
    uint8_t mask = (uint8_t)(0 - (uint8_t)((diff | (uint8_t)-diff) >> 7)); /* 0xff if differ */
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
