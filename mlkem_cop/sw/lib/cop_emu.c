/* Host emulator of the ML-KEM co-processor instruction set.
 *
 * Built with -DMLKEM_COP_EMU, mlkem_cop.h sends every instruction here instead
 * of issuing a custom-0 opcode. Each instruction runs at once, with the same
 * descriptor decoding and slot semantics as the hardware, using the reference
 * functions of mlkem.c (included below with its public names renamed so they do
 * not clash with mlkem_hw.c). This checks the instruction stream that a driver
 * such as mlkem_hw.c produces, on the host, against the KAT files.
 *
 * Not modelled: timing, queueing, and cache coherency (cop_fence is a no-op);
 * those are checked by the runs on CVA6.
 */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#define MLKEM_NO_OS_RNG
#define sha3_256            ref_sha3_256
#define sha3_512            ref_sha3_512
#define shake128            ref_shake128
#define shake256            ref_shake256
#define mlkem_keygen_derand ref_keygen_derand
#define mlkem_encaps_derand ref_encaps_derand
#define mlkem_decaps        ref_decaps
#include "mlkem.c"
#undef sha3_256
#undef sha3_512
#undef shake128
#undef shake256
#undef mlkem_keygen_derand
#undef mlkem_encaps_derand
#undef mlkem_decaps

#include "mlkem_cop.h"

static poly slot[32];

/* Co-processor sponge: mode from KINIT, padded on the first KSQUEEZE. */
static keccak_t sponge;
static uint8_t sponge_ds;
static int squeezing;

static const unsigned mode_rate[4] = {136, 72, 168, 136};
static const uint8_t mode_ds[4] = {0x06, 0x06, 0x1f, 0x1f};

static uint64_t exec_count;
static int range_flag;       /* status bit 2: PLOAD d=12 saw a value >= q */

static void fail(const char *msg, unsigned f7) {
    fprintf(stderr, "cop_emu: %s (funct7 0x%02x)\n", msg, f7);
    abort();
}

uint64_t cop_emu_exec(unsigned f7, uint64_t rs1, uint64_t rs2) {
    unsigned dst = rs2 & 31, sa = (rs2 >> 5) & 31, sb = (rs2 >> 10) & 31;
    unsigned d = (rs2 >> 15) & 15, acc = (rs2 >> 19) & 1, cmp = (rs2 >> 20) & 1;
    unsigned n0 = (rs2 >> 24) & 255, n1 = (rs2 >> 32) & 255;
    uint32_t len = (uint32_t)(rs2 >> 40);
    uint8_t *mem = (uint8_t *)(uintptr_t)rs1;
    init_tables();
    exec_count++;

    switch (f7) {
    case 0x00: {                                           /* PSYNC: report and clear */
        uint64_t st = range_flag ? 4 : 0;
        range_flag = 0;
        return st;
    }
    case 0x01: return rs2 == 2 ? exec_count : 0;           /* PSTAT */
    case 0x02:                                             /* PLOAD */
        if (rs1 & 7) fail("PLOAD address not 8-byte aligned", f7);
        if (d < 1 || d > 12) fail("bad d", f7);
        decode(&slot[dst], mem, (int)d);
        if (d == 12 && !cmp)
            for (int i = 0; i < N; i++) range_flag |= slot[dst].c[i] >= Q;
        if (cmp) for (int i = 0; i < N; i++) slot[dst].c[i] = decompress(slot[dst].c[i], (int)d);
        return 0;
    case 0x03: {                                           /* PSTORE */
        if (rs1 & 7) fail("PSTORE address not 8-byte aligned", f7);
        if (d < 1 || d > 12) fail("bad d", f7);
        poly c = slot[sa];
        if (cmp) for (int i = 0; i < N; i++) c.c[i] = compress(c.c[i], (int)d);
        encode(mem, &c, (int)d);
        return 0;
    }
    case 0x04:                                             /* KINIT */
        if (n1 > 3) fail("bad Keccak mode", f7);
        kec_init(&sponge, mode_rate[n1]); sponge_ds = mode_ds[n1]; squeezing = 0;
        return 0;
    case 0x05:                                             /* KABSORB */
        if (squeezing) fail("KABSORB after KSQUEEZE", f7);
        kec_absorb(&sponge, mem, len);
        return 0;
    case 0x06:                                             /* KSQUEEZE */
        if (!squeezing) { kec_finalize(&sponge, sponge_ds); squeezing = 1; }
        kec_squeeze(&sponge, mem, len);
        return 0;
    case 0x07:                                             /* GENA */
        sample_ntt(&slot[dst], mem, (uint8_t)n0, (uint8_t)n1);
        squeezing = 1;                                     /* sponge clobbered */
        return 0;
    case 0x08: {                                           /* NOISE */
        uint8_t buf[64 * 3];
        if (n1 != 2 && n1 != 3) fail("bad eta", f7);
        prf(buf, (int)n1, mem, (uint8_t)n0);
        cbd(&slot[dst], buf, (int)n1);
        squeezing = 1;
        return 0;
    }
    case 0x09: ntt(&slot[dst]); return 0;                  /* NTT */
    case 0x0A: invntt(&slot[dst]); return 0;               /* INTT */
    case 0x0B: {                                           /* BASEMUL */
        poly r;
        if (acc) r = slot[dst]; else memset(&r, 0, sizeof r);
        basemul_acc(&r, &slot[sa], &slot[sb]);
        slot[dst] = r;
        return 0;
    }
    case 0x0C: poly_add(&slot[dst], &slot[sa], &slot[sb]); return 0;   /* PADD */
    case 0x0D: poly_sub(&slot[dst], &slot[sa], &slot[sb]); return 0;   /* PSUB */
    case 0x0E: memset(&slot[dst], 0, sizeof slot[dst]); return 0;      /* PZERO */
    case 0x10: slot[dst].c[n0] = (uint16_t)(rs1 & 0xFFF); return 0;    /* PWRC (n0 < 256) */
    case 0x11: return slot[sa].c[n0];                                   /* PRDC */
    default: fail("unsupported instruction", f7);
    }
    return 0;
}
