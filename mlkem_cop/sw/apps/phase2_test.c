/* Phase 2 test of the ML-KEM co-processor on CVA6 (bare metal).
 *
 * Checks PLOAD / PSTORE through the co-processor's own AXI port against the
 * C reference (same formulas as mlkem.c):
 *   - PLOAD  d = 1,4,5,10,11,12, raw and with Decompress_d
 *   - PSTORE d = 12 raw, and d = 1,4,5,10,11 with Compress_d
 *   - a 384-byte transfer crossing a 4 KiB boundary (burst splitting)
 *   - coherency: the CPU has the output lines cached before PSTORE and the
 *     input freshly written before PLOAD
 *   - encode/decode round trip of a K = 3 vector (as in ek)
 * Returns 0 when every check passes.
 */
#include <stdint.h>
#include "mlkem_cop.h"
#include "uart_print.h"

#define N 256
#define Q 3329

/* ---------------------------------------------------- C reference (mlkem.c) */
static void encode(uint8_t *out, const uint16_t *f, int d) {
    uint32_t acc = 0; int bits = 0; unsigned o = 0;
    for (int i = 0; i < N; i++) {
        acc |= (uint32_t)f[i] << bits; bits += d;
        while (bits >= 8) { out[o++] = acc & 255; acc >>= 8; bits -= 8; }
    }
}
static void decode(uint16_t *f, const uint8_t *in, int d) {
    uint32_t acc = 0; int bits = 0; unsigned o = 0;
    for (int i = 0; i < N; i++) {
        while (bits < d) { acc |= (uint32_t)in[o++] << bits; bits += 8; }
        f[i] = acc & ((1u << d) - 1); acc >>= d; bits -= d;
    }
}
static uint16_t compress(uint16_t x, int d) { return (uint16_t)((((uint32_t)x << d) + Q / 2) / Q) & ((1u << d) - 1); }
static uint16_t decompress(uint16_t y, int d) { return (uint16_t)(((uint32_t)y * Q + (1u << (d - 1))) >> d); }

/* ---------------------------------------------------- test data */
static uint8_t  bytes[384] __attribute__((aligned(64)));
static uint8_t  out[384]   __attribute__((aligned(64)));
static uint8_t  exp_bytes[384];
static uint16_t poly[N], ref[N];
static uint8_t  page[3 * 4096] __attribute__((aligned(4096)));  /* for the 4 KiB crossings */
static uint8_t  vec[3 * 384] __attribute__((aligned(64)));
static uint8_t  vec_out[3 * 384] __attribute__((aligned(64)));

static uint32_t lfsr = 0xACE1u;
static uint32_t rnd(void) { lfsr ^= lfsr << 13; lfsr ^= lfsr >> 17; lfsr ^= lfsr << 5; return lfsr; }
static inline uint64_t rdcycle(void) { uint64_t c; __asm__ volatile("rdcycle %0" : "=r"(c)); return c; }

static int fail;

static void report(const char *what, unsigned d, int bad) {
    uart_puts(what); uart_puts(" d="); uart_putu(d);
    uart_puts(bad ? ": FAIL (" : ": ok ("); uart_putu(bad); uart_puts(" mismatches)\n");
    fail += bad != 0;
}

static int check_slot(unsigned s, const uint16_t *e) {
    int bad = 0;
    for (int i = 0; i < N; i++) {
        uint16_t g = cop_rdc(s, i);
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

static int check_bytes(const uint8_t *g, const uint8_t *e, unsigned n) {
    int bad = 0;
    for (unsigned i = 0; i < n; i++) {
        if (g[i] != e[i]) {
            if (bad < 3) {
                uart_puts("  byte "); uart_putu(i); uart_puts(" got "); uart_putx(g[i]);
                uart_puts(" expected "); uart_putx(e[i]); uart_puts("\n");
            }
            bad++;
        }
    }
    return bad;
}

static void put_slot(unsigned s, const uint16_t *v) { for (int i = 0; i < N; i++) cop_wrc(s, i, v[i]); }

int main(void) {
    static const unsigned ds[] = {1, 4, 5, 10, 11, 12};

    /* ---- PLOAD, raw and with decompression */
    for (unsigned k = 0; k < 6; k++) {
        unsigned d = ds[k];
        for (unsigned i = 0; i < 32 * d; i++) bytes[i] = rnd();
        cop_fence();
        cop_load(1, bytes, d, 0);
        decode(ref, bytes, d);
        report("PLOAD raw         ", d, check_slot(1, ref));
        if (d < 12) {
            cop_load(2, bytes, d, 1);
            for (int i = 0; i < N; i++) ref[i] = decompress(ref[i], d);
            report("PLOAD decompress  ", d, check_slot(2, ref));
        }
    }

    /* ---- PSTORE, raw (d = 12) and with compression. The output buffer is read
     * by the CPU first so its lines are in the D-cache when PSTORE writes it. */
    for (unsigned k = 0; k < 6; k++) {
        unsigned d = ds[k];
        for (int i = 0; i < N; i++) poly[i] = rnd() % Q;
        poly[0] = 0; poly[1] = Q - 1; poly[2] = Q / 2; poly[3] = Q / 2 + 1;
        put_slot(3, poly);
        volatile uint8_t sink = 0;
        for (unsigned i = 0; i < sizeof out; i++) { out[i] = 0x5A; sink ^= out[i]; }
        cop_fence();
        cop_store(out, 3, d, d < 12);
        cop_sync();
        cop_fence();
        for (int i = 0; i < N; i++) ref[i] = (d < 12) ? compress(poly[i], d) : poly[i];
        encode(exp_bytes, ref, d);
        int bad = check_bytes(out, exp_bytes, 32 * d);
        /* bytes after the transfer must be untouched */
        for (unsigned i = 32 * d; i < sizeof out; i++) bad += out[i] != 0x5A;
        report(d < 12 ? "PSTORE compress   " : "PSTORE raw        ", d, bad);
    }

    /* ---- 4 KiB boundary: 384 bytes starting 200 bytes before the boundary */
    {
        uint8_t *p = page + 4096 - 200;
        for (unsigned i = 0; i < 384; i++) p[i] = rnd();
        cop_fence();
        cop_load(4, p, 12, 0);
        decode(ref, p, 12);
        report("PLOAD across 4K   ", 12, check_slot(4, ref));
        uint8_t *q = page + 8192 - 104;  /* crosses the next boundary, no overlap with p */
        cop_store(q, 4, 12, 0);
        cop_sync();
        cop_fence();
        report("PSTORE across 4K  ", 12, check_bytes(q, p, 384));
    }

    /* ---- K = 3 vector round trip, timed. Values are reduced, as in a valid ek. */
    {
        for (int j = 0; j < 3; j++) {
            for (int i = 0; i < N; i++) poly[i] = rnd() % Q;
            encode(vec + 384 * j, poly, 12);
        }
        cop_fence();
        cop_sync();
        uint64_t busy0 = cop_stat(COP_STAT_BUSYCYC);
        uint64_t t0 = rdcycle();
        for (int j = 0; j < 3; j++) cop_load(10 + j, vec + 384 * j, 12, 0);
        for (int j = 0; j < 3; j++) cop_store(vec_out + 384 * j, 10 + j, 12, 0);
        cop_sync();
        uint64_t t1 = rdcycle();
        uint64_t busy1 = cop_stat(COP_STAT_BUSYCYC);
        cop_fence();
        report("ek round trip     ", 12, check_bytes(vec_out, vec, sizeof vec));
        uart_puts("3x PLOAD + 3x PSTORE (d=12): "); uart_putu(t1 - t0);
        uart_puts(" CPU cycles, "); uart_putu(busy1 - busy0); uart_puts(" co-processor busy cycles\n");
    }

    uint64_t st = cop_stat(COP_STAT_STATUS);
    uart_puts("status "); uart_putx(st); uart_puts("\n");
    if (st & 2) { uart_puts("AXI error flagged\n"); fail++; }

    uart_puts(fail ? "Phase 2 test: FAILED\n" : "Phase 2 test: PASSED\n");
    uart_flush();
    return fail != 0;
}
