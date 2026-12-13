/* Phase 5 test of the ML-KEM co-processor on CVA6 (bare metal).
 *
 * Checks NTT, INTT and BASEMUL against ntt(), invntt() and basemul_acc() of
 * mlkem.c:
 *   - NTT of reduced inputs and of unreduced 12-bit inputs (as after
 *     ByteDecode_12), INTT, and INTT(NTT(x)) == x
 *   - BASEMUL without and with accumulation, and a 3-term inner product
 *     (one row of A o s, as in KeyGen)
 *   - INTT(NTT(a) o NTT(b)) equals the schoolbook product a*b mod (X^256 + 1)
 *   - cycles of each instruction against the C code on CVA6
 * Returns 0 when every check passes.
 */
#include <stdint.h>
#include "mlkem_cop.h"
#include "uart_print.h"

#define N 256
#define Q 3329

/* ---------------------------------------------------- C reference (mlkem.c) */
static uint16_t Z[128], Z2[128];
static uint16_t powq(uint32_t b, unsigned e) {
    uint32_t r = 1;
    while (e) { if (e & 1) r = r * b % Q; b = b * b % Q; e >>= 1; }
    return (uint16_t)r;
}
static void init_tables(void) {
    for (unsigned i = 0; i < 128; i++) {
        unsigned r = 0;
        for (int b = 0; b < 7; b++) r |= ((i >> b) & 1u) << (6 - b);
        Z[i] = powq(17, r);
        Z2[i] = powq(17, 2 * r + 1);
    }
}
static void ntt(uint16_t *p) {
    unsigned k = 1;
    for (int len = 128; len >= 2; len >>= 1)
        for (int st = 0; st < N; st += 2 * len) {
            uint32_t z = Z[k++];
            for (int j = st; j < st + len; j++) {
                uint16_t t = z * p[j + len] % Q;
                p[j + len] = (p[j] + Q - t) % Q;
                p[j] = (p[j] + t) % Q;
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
        uint32_t c0 = (a0 * b0 + (a1 * b1 % Q) * Z2[i]) % Q;
        uint32_t c1 = (a0 * b1 + a1 * b0) % Q;
        r[2*i]   = (r[2*i]   + c0) % Q;
        r[2*i+1] = (r[2*i+1] + c1) % Q;
    }
}

/* ---------------------------------------------------- test data */
static uint16_t x[N], y[N], ref[N], acc[N], prod[N];
static uint16_t s[3][N], arow[3][N];

static uint32_t lfsr = 0x1B873593u;
static uint32_t rnd(void) { lfsr ^= lfsr << 13; lfsr ^= lfsr >> 17; lfsr ^= lfsr << 5; return lfsr; }
static inline uint64_t rdcycle(void) { uint64_t c; __asm__ volatile("rdcycle %0" : "=r"(c)); return c; }

static int fail;

static void put_slot(unsigned sl, const uint16_t *v) { for (int i = 0; i < N; i++) cop_wrc(sl, i, v[i]); }
static void copy(uint16_t *d, const uint16_t *v) { for (int i = 0; i < N; i++) d[i] = v[i]; }

static int check_slot(unsigned sl, const uint16_t *e) {
    int bad = 0;
    for (int i = 0; i < N; i++) {
        uint16_t g = cop_rdc(sl, i);
        if (g != e[i]) {
            if (bad < 3) {
                uart_puts("  coef "); uart_putu(i); uart_puts(" got "); uart_putu(g);
                uart_puts(" expected "); uart_putu(e[i]); uart_puts("\n");
            }
            bad++;
        }
    }
    return bad;
}

static void report(const char *what, int bad) {
    uart_puts(what); uart_puts(bad ? ": FAIL (" : ": ok ("); uart_putu(bad); uart_puts(" mismatches)\n");
    fail += bad != 0;
}

/* Cycles of one co-processor instruction (busy counter) for the timing table. */
static uint64_t busy(void) { cop_sync(); return cop_stat(COP_STAT_BUSYCYC); }

int main(void) {
    init_tables();

    /* ---- NTT of reduced and unreduced inputs */
    for (int i = 0; i < N; i++) x[i] = rnd() % Q;
    x[0] = 0; x[1] = Q - 1;
    put_slot(1, x);
    cop_ntt(1);
    copy(ref, x); ntt(ref);
    report("NTT reduced input", check_slot(1, ref));

    for (int i = 0; i < N; i++) y[i] = rnd() & 0xFFF;
    y[0] = 4095; y[128] = 4095;
    put_slot(2, y);
    cop_ntt(2);
    copy(ref, y); ntt(ref);
    report("NTT 12-bit input", check_slot(2, ref));

    /* ---- INTT, and the round trip */
    for (int i = 0; i < N; i++) y[i] = rnd() % Q;
    put_slot(3, y);
    cop_intt(3);
    copy(ref, y); invntt(ref);
    report("INTT", check_slot(3, ref));

    put_slot(4, x);
    cop_ntt(4);
    cop_intt(4);
    report("INTT(NTT(x)) == x", check_slot(4, x));

    /* ---- BASEMUL without and with accumulation */
    for (int i = 0; i < N; i++) { x[i] = rnd() % Q; y[i] = rnd() % Q; acc[i] = rnd() % Q; }
    put_slot(5, x); put_slot(6, y); put_slot(7, acc);
    cop_basemul(8, 5, 6, 0);
    for (int i = 0; i < N; i++) ref[i] = 0;
    basemul_acc(ref, x, y);
    report("BASEMUL", check_slot(8, ref));
    cop_basemul(7, 5, 6, 1);
    copy(ref, acc); basemul_acc(ref, x, y);
    report("BASEMUL accumulate", check_slot(7, ref));

    /* ---- one row of A o s: t = sum_j A[j] o s[j] */
    for (int j = 0; j < 3; j++)
        for (int i = 0; i < N; i++) { arow[j][i] = rnd() % Q; s[j][i] = rnd() % Q; }
    for (int j = 0; j < 3; j++) { put_slot(10 + j, arow[j]); put_slot(13 + j, s[j]); }
    cop_basemul(16, 10, 13, 0);
    cop_basemul(16, 11, 14, 1);
    cop_basemul(16, 12, 15, 1);
    for (int i = 0; i < N; i++) ref[i] = 0;
    for (int j = 0; j < 3; j++) basemul_acc(ref, arow[j], s[j]);
    report("inner product of 3", check_slot(16, ref));

    /* ---- independent check: polynomial product in Z_q[X]/(X^256 + 1) */
    for (int i = 0; i < N; i++) { x[i] = rnd() % Q; y[i] = rnd() % Q; }
    for (int i = 0; i < N; i++) prod[i] = 0;
    for (int i = 0; i < N; i++)
        for (int j = 0; j < N; j++) {
            uint32_t t = (uint32_t)x[i] * y[j] % Q;
            int k = i + j;
            if (k < N) prod[k] = (prod[k] + t) % Q;
            else       prod[k - N] = (prod[k - N] + Q - t) % Q;  /* X^256 = -1 */
        }
    put_slot(17, x); put_slot(18, y);
    cop_ntt(17); cop_ntt(18);
    cop_basemul(19, 17, 18, 0);
    cop_intt(19);
    report("INTT(NTT(a) o NTT(b)) == a*b", check_slot(19, prod));

    /* ---- cycles: co-processor busy cycles vs C on CVA6 */
    {
        uint64_t b0 = busy(); cop_ntt(20);             uint64_t b1 = busy();
        cop_intt(20);                                  uint64_t b2 = busy();
        cop_basemul(21, 17, 18, 1);                    uint64_t b3 = busy();
        uint64_t t0 = rdcycle(); ntt(ref);             uint64_t t1 = rdcycle();
        invntt(ref);                                   uint64_t t2 = rdcycle();
        basemul_acc(acc, x, y);                        uint64_t t3 = rdcycle();
        uart_puts("NTT:     "); uart_putu(b1 - b0); uart_puts(" busy cycles, C on CVA6: "); uart_putu(t1 - t0); uart_puts("\n");
        uart_puts("INTT:    "); uart_putu(b2 - b1); uart_puts(" busy cycles, C on CVA6: "); uart_putu(t2 - t1); uart_puts("\n");
        uart_puts("BASEMUL: "); uart_putu(b3 - b2); uart_puts(" busy cycles, C on CVA6: "); uart_putu(t3 - t2); uart_puts("\n");
    }

    uart_puts(fail ? "Phase 5 test: FAILED\n" : "Phase 5 test: PASSED\n");
    uart_flush();
    return fail != 0;
}
