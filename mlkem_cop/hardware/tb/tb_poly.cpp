// C++ driver of tb_poly: compares NTT, INTT and BASEMUL of the poly unit with
// ntt(), invntt() and basemul_acc() of mlkem.c on random inputs, and prints the
// cycles of each operation.
#include "Vtb_poly.h"
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <random>

static const int N = 256, Q = 3329;
static uint16_t Z[128], Z2[128];
static uint16_t powq(uint32_t b, unsigned e) { uint32_t r = 1; while (e) { if (e & 1) r = r * b % Q; b = b * b % Q; e >>= 1; } return r; }
static void init_tables() {
    for (unsigned i = 0; i < 128; i++) {
        unsigned r = 0; for (int b = 0; b < 7; b++) r |= ((i >> b) & 1u) << (6 - b);
        Z[i] = powq(17, r); Z2[i] = powq(17, 2 * r + 1);
    }
}
static void ntt(uint16_t *p) {
    unsigned k = 1;
    for (int len = 128; len >= 2; len >>= 1)
        for (int st = 0; st < N; st += 2 * len) {
            uint32_t z = Z[k++];
            for (int j = st; j < st + len; j++) {
                uint16_t t = z * p[j + len] % Q;
                p[j + len] = (p[j] + Q - t) % Q; p[j] = (p[j] + t) % Q;
            }
        }
}
static void invntt(uint16_t *p) {
    unsigned k = 127;
    for (int len = 2; len <= 128; len <<= 1)
        for (int st = 0; st < N; st += 2 * len) {
            uint32_t z = Z[k--];
            for (int j = st; j < st + len; j++) {
                uint16_t t = p[j];
                p[j] = (t + p[j + len]) % Q;
                p[j + len] = z * ((p[j + len] + Q - t) % Q) % Q;
            }
        }
    for (int i = 0; i < N; i++) p[i] = p[i] * 3303u % Q;
}
static void basemul_acc(uint16_t *r, const uint16_t *a, const uint16_t *b) {
    for (int i = 0; i < 128; i++) {
        uint32_t a0 = a[2*i], a1 = a[2*i+1], b0 = b[2*i], b1 = b[2*i+1];
        r[2*i]   = (r[2*i]   + (a0 * b0 + (a1 * b1 % Q) * Z2[i]) % Q) % Q;
        r[2*i+1] = (r[2*i+1] + (a0 * b1 + a1 * b0) % Q) % Q;
    }
}

static Vtb_poly *t;
static uint64_t cyc;
static void tick() { t->clk_i = 0; t->eval(); t->clk_i = 1; t->eval(); cyc++; }

// A memory row holds 8 coefficients, 12 bits each (96 bits = 3 Verilator words).
static void put(int slot, const uint16_t *v) {
    for (int r = 0; r < 32; r++) {
        t->h_en_i = 1; t->h_we_i = 1; t->h_addr_i = (slot << 5) | r;
        for (int k = 0; k < 3; k++) t->h_wdata_i[k] = 0;
        for (int l = 0; l < 8; l++) {
            unsigned b = 12 * l; uint64_t c = v[8 * r + l];
            t->h_wdata_i[b / 32] |= (uint32_t)(c << (b % 32));
            if (b % 32 > 20) t->h_wdata_i[b / 32 + 1] |= (uint32_t)(c >> (32 - b % 32));
        }
        tick();
    }
    t->h_en_i = 0; t->h_we_i = 0;
}
static void get(int slot, uint16_t *v) {
    for (int r = 0; r < 32; r++) {
        t->h_en_i = 1; t->h_we_i = 0; t->h_addr_i = (slot << 5) | r; tick();
        t->eval();
        for (int l = 0; l < 8; l++) {
            unsigned b = 12 * l;
            uint64_t w = t->h_rdata_o[b / 32] | (b / 32 < 2 ? (uint64_t)t->h_rdata_o[b / 32 + 1] << 32 : 0);
            v[8 * r + l] = (w >> (b % 32)) & 0xFFF;
        }
    }
    t->h_en_i = 0;
}
static uint64_t run(int op, int dst, int sa = 0, int sb = 0, int acc = 0) {
    t->op_i = op; t->dst_i = dst; t->sa_i = sa; t->sb_i = sb; t->acc_i = acc;
    t->start_i = 1; tick(); t->start_i = 0;
    uint64_t c0 = cyc;
    while (!t->done_o) { tick(); if (cyc - c0 > 100000) { printf("timeout\n"); exit(2); } }
    tick();
    return cyc - c0 + 1;
}
static int fails;
static void check(const char *what, int slot, const uint16_t *e) {
    uint16_t g[N]; get(slot, g); int bad = 0;
    for (int i = 0; i < N; i++) if (g[i] != e[i]) { if (bad < 3) printf("  %s coef %d got %u expected %u\n", what, i, g[i], e[i]); bad++; }
    if (bad) fails++;
    if (bad || !strcmp(what, "last")) printf("%s: %d mismatches\n", what, bad);
}

int main() {
    init_tables();
    t = new Vtb_poly;
    t->rst_ni = 0; tick(); tick(); t->rst_ni = 1; tick();
    std::mt19937 g(1);
    uint16_t x[N], y[N], a[N], r[N];
    uint64_t cn = 0, ci = 0, cb = 0, cadd = 0;
    for (int it = 0; it < 200; it++) {
        int lim = (it & 1) ? 4096 : Q;   // odd runs: unreduced 12-bit inputs to NTT
        for (int i = 0; i < N; i++) { x[i] = g() % lim; y[i] = g() % Q; a[i] = g() % Q; }
        if (it == 1) for (int i = 0; i < N; i++) x[i] = 4095;
        int s1 = g() % 32, s2 = (s1 + 1 + g() % 31) % 32, s3 = (s2 + 1) % 32 == s1 ? (s2 + 2) % 32 : (s2 + 1) % 32;
        put(s1, x); cn = run(0, s1); memcpy(r, x, sizeof r); ntt(r); check("NTT", s1, r);
        put(s2, y); ci = run(1, s2); memcpy(r, y, sizeof r); invntt(r); check("INTT", s2, r);
        uint16_t xx[N]; for (int i = 0; i < N; i++) xx[i] = g() % Q;
        put(s1, xx); run(0, s1); run(1, s1); check("INTT(NTT)", s1, xx);
        put(s1, x); put(s2, y); put(s3, a);
        for (int i = 0; i < N; i++) x[i] %= Q;
        put(s1, x);
        int acc = it & 2;
        cb = run(2, s3, s1, s2, acc ? 1 : 0);
        if (acc) memcpy(r, a, sizeof r); else memset(r, 0, sizeof r);
        basemul_acc(r, x, y); check(acc ? "BASEMUL acc" : "BASEMUL", s3, r);
        // PADD / PSUB, including dst == sa
        put(s1, x); put(s2, y);
        cadd = run(3, s3, s1, s2);
        for (int i = 0; i < N; i++) r[i] = (x[i] + y[i]) % Q;
        check("PADD", s3, r);
        run(4, s1, s1, s2);
        for (int i = 0; i < N; i++) r[i] = (x[i] + Q - y[i]) % Q;
        check("PSUB dst==sa", s1, r);
        // operations back to back, without idle cycles in between
        put(s1, x); put(s2, y); put(s3, a);
        run(0, s1); run(2, s3, s1, s2, 1); run(1, s3); run(3, s3, s3, s2); run(2, s1, s3, s2, 0); run(4, s1, s1, s2);
        { uint16_t n[N], c[N]; memcpy(n, x, sizeof n); ntt(n); memcpy(c, a, sizeof c);
          basemul_acc(c, n, y); invntt(c);
          for (int i = 0; i < N; i++) c[i] = (c[i] + y[i]) % Q;
          memset(r, 0, sizeof r); basemul_acc(r, c, y);
          for (int i = 0; i < N; i++) r[i] = (r[i] + Q - y[i]) % Q;
          check("chain dst", s3, c); check("chain", s1, r); }
        // aliasing used by the driver: dst == sa
        put(s1, x); put(s2, y); run(2, s1, s1, s2, 1);
        memcpy(r, x, sizeof r); basemul_acc(r, x, y); check("BASEMUL dst==sa acc", s1, r);
    }
    printf("cycles: NTT %lu INTT %lu BASEMUL %lu PADD %lu\n", cn, ci, cb, cadd);
    printf(fails ? "poly unit test: FAILED (%d)\n" : "poly unit test: PASSED\n", fails);
    delete t;
    return fails != 0;
}
