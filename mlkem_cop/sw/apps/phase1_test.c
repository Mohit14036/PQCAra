/* Phase 1 test of the ML-KEM co-processor on CVA6 (bare metal).
 *
 * Checks the CV-X-IF front end, the in-order queue and the poly memory:
 *   - PWRC/PRDC round trip on every coefficient of a slot
 *   - PADD, PSUB, PZERO against the C reference (same formulas as mlkem.c)
 *   - in-place operation (dst equal to a source)
 *   - PSTAT counters and cycles for one PADD
 * Returns 0 when every check passes.
 */
#include <stdint.h>
#include "mlkem_cop.h"
#include "uart_print.h"

#define N 256
#define Q 3329

static uint16_t a[N], b[N], ref[N];
static uint32_t lfsr = 0x1234567u;

static uint32_t rnd(void) {
    lfsr ^= lfsr << 13; lfsr ^= lfsr >> 17; lfsr ^= lfsr << 5;
    return lfsr;
}

static inline uint64_t rdcycle(void) {
    uint64_t c; __asm__ volatile("rdcycle %0" : "=r"(c)); return c;
}

static void put_slot(unsigned s, const uint16_t *v) {
    for (int i = 0; i < N; i++) cop_wrc(s, i, v[i]);
}

/* Compare a slot with the expected array; returns the number of mismatches. */
static int check_slot(const char *name, unsigned s, const uint16_t *exp) {
    int bad = 0;
    for (int i = 0; i < N; i++) {
        uint16_t got = cop_rdc(s, i);
        if (got != exp[i]) {
            if (bad < 4) {
                uart_puts("  "); uart_puts(name); uart_puts(": coef "); uart_putu(i);
                uart_puts(" got "); uart_putu(got); uart_puts(" expected "); uart_putu(exp[i]);
                uart_puts("\n");
            }
            bad++;
        }
    }
    uart_puts(name); uart_puts(bad ? ": FAIL (" : ": ok ("); uart_putu(bad); uart_puts(" mismatches)\n");
    return bad;
}

int main(void) {
    int fail = 0;

    /* a: any 12-bit value (as after ByteDecode_12, which does not reduce);
     * b: reduced values. Corner values at the start. */
    for (int i = 0; i < N; i++) { a[i] = rnd() & 0xFFF; b[i] = rnd() % Q; }
    a[0] = 0;    b[0] = 0;
    a[1] = Q-1;  b[1] = Q-1;
    a[2] = 4095; b[2] = Q-1;
    a[3] = 0;    b[3] = Q-1;
    a[4] = Q;    b[4] = 1;

    put_slot(1, a);
    put_slot(2, b);
    fail += check_slot("PWRC/PRDC slot 1", 1, a);
    fail += check_slot("PWRC/PRDC slot 2", 2, b);

    cop_add(3, 1, 2);
    for (int i = 0; i < N; i++) ref[i] = (a[i] + b[i]) % Q;
    fail += check_slot("PADD 3 = 1 + 2", 3, ref);

    cop_sub(4, 1, 2);
    for (int i = 0; i < N; i++) ref[i] = (a[i] + Q - b[i]) % Q;
    fail += check_slot("PSUB 4 = 1 - 2", 4, ref);

    put_slot(5, a);
    cop_zero(5);
    for (int i = 0; i < N; i++) ref[i] = 0;
    fail += check_slot("PZERO 5", 5, ref);

    /* In place: slot 2 = slot 2 + slot 3, then slot 31 (last slot) = 2 - 3. */
    cop_add(2, 2, 3);
    for (int i = 0; i < N; i++) ref[i] = (b[i] + (a[i] + b[i]) % Q) % Q;
    fail += check_slot("PADD in place 2 += 3", 2, ref);
    cop_sub(31, 2, 3);
    for (int i = 0; i < N; i++) ref[i] = b[i];  /* (b + c) - c = b */
    fail += check_slot("PSUB slot 31 = 2 - 3", 31, ref);

    /* Several operations queued back to back before one PSYNC. */
    /* Slot 31 holds b (reduced), so it may be subtracted. */
    cop_zero(6);
    cop_add(6, 6, 31);  /* 6 = b         */
    cop_add(6, 6, 31);  /* 6 = 2b mod q  */
    cop_sub(6, 6, 31);  /* 6 = b         */
    for (int i = 0; i < N; i++) ref[i] = b[i];
    fail += check_slot("queued chain on slot 6", 6, ref);

    /* Timing of one PADD seen from the CPU, and the co-processor counters. */
    cop_sync();
    uint64_t busy0 = cop_stat(COP_STAT_BUSYCYC);
    uint64_t t0 = rdcycle();
    cop_add(7, 1, 2);
    cop_sync();
    uint64_t t1 = rdcycle();
    uint64_t busy1 = cop_stat(COP_STAT_BUSYCYC);
    uart_puts("PADD: "); uart_putu(t1 - t0); uart_puts(" CPU cycles incl. PSYNC, ");
    uart_putu(busy1 - busy0); uart_puts(" co-processor busy cycles\n");
    uart_puts("instructions executed: "); uart_putu(cop_stat(COP_STAT_EXECCNT));
    uart_puts(", status "); uart_putx(cop_stat(COP_STAT_STATUS)); uart_puts("\n");

    uart_puts(fail ? "Phase 1 test: FAILED\n" : "Phase 1 test: PASSED\n");
    uart_flush();
    return fail != 0;
}
