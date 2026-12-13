/* Phase 7 test: commit at retirement, kills, and per-line coherency.
 *
 * Part A - exceptions. Each co-processor instruction follows a misaligned load
 *   whose exception flushes the CVA6 pipeline after the co-processor
 *   instruction has been offloaded. The trap handler skips the load, the
 *   instruction is fetched and offloaded again, and the killed copy must not
 *   run. Checked with instructions that are wrong when executed twice:
 *   BASEMUL with accumulation, KABSORB, and NTT in place; plus the
 *   co-processor counters (executed == issued, killed > 0).
 * Part B - timer interrupts at random intervals of 0.4 to 2 k cycles while
 *   the KAT vectors run through mlkem_hw.c (per-line coherency, PSYNC answers
 *   dropped by kills).
 * Part C - KeyGen / Encaps / Decaps cycles with interrupts off, to compare
 *   with Phase 6 (whole-cache fences).
 * Returns 0 when every check passes.
 */
#include <stdint.h>
#include "mlkem.h"
#include "mlkem_cop.h"
#include "uart_print.h"
#include "ref_keccak.h"
#include "kat_vectors.h"

#ifndef KAT_IRQ_RUN
#define KAT_IRQ_RUN 10
#endif

#define N 256
#define Q 3329

/* ------------------------------------------------------------- trap handling */
#define CLINT_MTIMECMP (*(volatile uint64_t *)(uintptr_t)0x02004000)
#define CLINT_MTIME    (*(volatile uint64_t *)(uintptr_t)0x0200BFF8)

static volatile uint64_t n_irq, n_exc;
static volatile int irq_on;
static uint32_t irq_lfsr = 0x2545F491u;

static void next_timer(void) {
    irq_lfsr ^= irq_lfsr << 13; irq_lfsr ^= irq_lfsr >> 17; irq_lfsr ^= irq_lfsr << 5;
    /* mtime advances every 4 CPU cycles in the testharness */
    CLINT_MTIMECMP = irq_on ? CLINT_MTIME + 100 + irq_lfsr % 400 : ~0ull;
}

__attribute__((interrupt("machine"), aligned(4))) static void trap_handler(void) {
    uint64_t cause, epc;
    __asm__ volatile("csrr %0, mcause" : "=r"(cause));
    if ((int64_t)cause < 0) {                       /* machine timer interrupt */
        n_irq++;
        next_timer();
    } else {                                        /* misaligned load: skip it */
        __asm__ volatile("csrr %0, mepc" : "=r"(epc));
        __asm__ volatile("csrw mepc, %0" : : "r"(epc + 4));
        n_exc++;
    }
}

static void trap_setup(void) {
    __asm__ volatile("csrw mtvec, %0" : : "r"((uintptr_t)trap_handler));
    CLINT_MTIMECMP = ~0ull;
    __asm__ volatile("csrs mie, %0" : : "r"(1ull << 7));      /* MTIE */
    __asm__ volatile("csrs mstatus, %0" : : "r"(1ull << 3));  /* MIE */
}

static void irq_enable(int on) { irq_on = on; next_timer(); }

/* A 4-byte ld from an odd address: raises a load-address-misaligned exception
 * when it reaches the commit stage. */
static uint64_t odd_word[2];
static inline void bad_load(void) {
    uint64_t v;
    __asm__ volatile(".option push\n\t.option norvc\n\tld %0, 0(%1)\n\t.option pop"
                     : "=r"(v) : "r"((uintptr_t)odd_word + 1) : "memory");
}

/* ------------------------------------------------------------- C reference */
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
static void basemul_acc(uint16_t *r, const uint16_t *a, const uint16_t *b) {
    for (int i = 0; i < 128; i++) {
        uint32_t a0 = a[2*i], a1 = a[2*i+1], b0 = b[2*i], b1 = b[2*i+1];
        r[2*i]   = (r[2*i]   + (a0 * b0 + (a1 * b1 % Q) * Z2[i]) % Q) % Q;
        r[2*i+1] = (r[2*i+1] + (a0 * b1 + a1 * b0) % Q) % Q;
    }
}

/* ------------------------------------------------------------- helpers */
static uint32_t lfsr = 0x1B873593u;
static uint32_t rnd(void) { lfsr ^= lfsr << 13; lfsr ^= lfsr >> 17; lfsr ^= lfsr << 5; return lfsr; }
static inline uint64_t rdcycle(void) { uint64_t c; __asm__ volatile("rdcycle %0" : "=r"(c)); return c; }

static int fail;
static void result(const char *what, int ok) {
    uart_puts(what); uart_puts(ok ? ": ok\n" : ": FAIL\n");
    fail += !ok;
}
static int eq(const uint8_t *a, const uint8_t *b, unsigned n) {
    uint8_t d = 0;
    for (unsigned i = 0; i < n; i++) d |= a[i] ^ b[i];
    return d == 0;
}
static void put_slot(unsigned sl, const uint16_t *v) { for (int i = 0; i < N; i++) cop_wrc(sl, i, v[i]); }
static int slot_is(unsigned sl, const uint16_t *e) {
    int bad = 0;
    for (int i = 0; i < N; i++) bad += cop_rdc(sl, i) != e[i];
    return bad == 0;
}
static uint64_t stat(unsigned sel) { cop_sync(); return cop_stat(sel); }

static uint16_t x[N], y[N], ref[N];
static uint8_t msg[8] __attribute__((aligned(16))) = {1, 2, 3, 4, 5, 6, 7};
static uint8_t rep[7 * 30], dig[32] __attribute__((aligned(16))), exp_dig[32];
static uint8_t pk[MLKEM_PK_BYTES] __attribute__((aligned(16)));
static uint8_t sk[MLKEM_SK_BYTES] __attribute__((aligned(16)));
static uint8_t ct[MLKEM_CT_BYTES] __attribute__((aligned(16)));
static uint8_t ss[32], ss2[32], ss3[32];

/* One KAT vector through mlkem_hw.c; returns 1 when everything matches. */
static int kat_one(int v) {
    const kat_vector_t *k = &kat_vectors[v];
    mlkem_keygen_derand(pk, sk, k->coins, k->coins + 32);
    int r = mlkem_encaps_derand(ct, ss, k->pk, k->m);
    mlkem_decaps(ss2, k->ct, k->sk);
    mlkem_decaps(ss3, k->ctbad, k->sk);
    return eq(pk, k->pk, MLKEM_PK_BYTES) && eq(sk, k->sk, MLKEM_SK_BYTES) && r == 0 &&
           eq(ct, k->ct, MLKEM_CT_BYTES) && eq(ss, k->ss, 32) && eq(ss2, k->ssdec, 32) &&
           eq(ss3, k->ssbad, 32);
}

int main(void) {
    init_tables();
    trap_setup();

    /* ---------------- Part A: exceptions after offload */
    {
        const int reps = 40;
        for (int i = 0; i < N; i++) { x[i] = rnd() % Q; y[i] = rnd() % Q; ref[i] = 0; }
        put_slot(1, x); put_slot(2, y);
        cop_zero(3);
        uint64_t e0 = stat(COP_STAT_EXECCNT), k0 = cop_stat(COP_STAT_KILLCNT), x0 = n_exc;
        for (int r = 0; r < reps; r++) { bad_load(); cop_basemul(3, 1, 2, 1); }
        uint64_t e1 = stat(COP_STAT_EXECCNT), k1 = cop_stat(COP_STAT_KILLCNT);
        for (int r = 0; r < reps; r++) basemul_acc(ref, x, y);
        result("BASEMUL acc x40 after exceptions", slot_is(3, ref));
        result("  each executed exactly once", e1 - e0 == (uint64_t)reps);
        result("  trap taken for every load", n_exc - x0 == (uint64_t)reps);
        uart_puts("  killed and re-offloaded: "); uart_putu(k1 - k0); uart_puts("\n");
        result("  kills happened", k1 > k0);

        /* KABSORB 7 bytes x30, each behind a faulting load */
        for (int i = 0; i < 30; i++) for (int j = 0; j < 7; j++) rep[7 * i + j] = msg[j];
        ref_hash(COP_SHAKE256, exp_dig, 32, rep, sizeof rep);
        cop_publish(msg, 7);
        cop_kinit(COP_SHAKE256);
        for (int r = 0; r < 30; r++) { bad_load(); cop_kabsorb(msg, 7); }
        cop_ksqueeze(dig, 32);
        cop_sync(); cop_acquire(dig, 32);
        result("KABSORB x30 after exceptions", eq(dig, exp_dig, 32));

        /* NTT in place, three times */
        for (int i = 0; i < N; i++) { x[i] = rnd() % Q; ref[i] = x[i]; }
        put_slot(4, x);
        for (int r = 0; r < 3; r++) { bad_load(); cop_ntt(4); ntt(ref); }
        result("NTT x3 in place after exceptions", slot_is(4, ref));
    }

    /* ---------------- Part C (first, interrupts off): cycles with per-line coherency */
    uint64_t c_kg, c_en, c_de;
    {
        const kat_vector_t *k = &kat_vectors[0];
        mlkem_keygen_derand(pk, sk, k->coins, k->coins + 32);   /* warm up */
        uint64_t t0 = rdcycle();
        mlkem_keygen_derand(pk, sk, k->coins, k->coins + 32);
        uint64_t t1 = rdcycle();
        mlkem_encaps_derand(ct, ss, k->pk, k->m);
        uint64_t t2 = rdcycle();
        mlkem_decaps(ss2, k->ct, k->sk);
        uint64_t t3 = rdcycle();
        c_kg = t1 - t0; c_en = t2 - t1; c_de = t3 - t2;
        result("KAT vector 0, interrupts off", kat_one(0));
    }

    /* ---------------- Part B: KATs under timer interrupts */
    {
        uint64_t k0 = stat(COP_STAT_KILLCNT), i0 = n_irq;
        int pass = 0;
        irq_enable(1);
        for (int v = 0; v < KAT_IRQ_RUN; v++) pass += kat_one(v);
        irq_enable(0);
        uint64_t k1 = stat(COP_STAT_KILLCNT);
        uart_puts("KAT with interrupts: "); uart_putu(pass); uart_puts(" / "); uart_putu(KAT_IRQ_RUN);
        uart_puts(" pass, "); uart_putu(n_irq - i0); uart_puts(" interrupts, ");
        uart_putu(k1 - k0); uart_puts(" co-processor instructions killed\n");
        result("KAT with interrupts", pass == KAT_IRQ_RUN && n_irq > i0);
    }

    uart_puts("KeyGen: "); uart_putu(c_kg); uart_puts(" CPU cycles\n");
    uart_puts("Encaps: "); uart_putu(c_en); uart_puts(" CPU cycles\n");
    uart_puts("Decaps: "); uart_putu(c_de); uart_puts(" CPU cycles\n");

    uart_puts(fail ? "Phase 7 test: FAILED\n" : "Phase 7 test: PASSED\n");
    uart_flush();
    return fail != 0;
}
