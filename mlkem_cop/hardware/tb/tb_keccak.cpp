// C++ driver of tb_keccak: runs KINIT/KABSORB/KSQUEEZE, GENA and NOISE on the
// Keccak unit and compares with mlkem.c (ref_mlkem.c), with and without AXI
// back-pressure.
#include "Vtb_keccak.h"
#include "svdpi.h"
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <random>
#include <cstdlib>

extern "C" {
void ref_gena(uint16_t out[256], const uint8_t rho[32], uint8_t j, uint8_t i);
void ref_noise(uint16_t out[256], const uint8_t sigma[32], uint8_t nonce, int eta);
void ref_hash(int mode, uint8_t *out, size_t outlen, const uint8_t *in, size_t len);
}

static const size_t MEM = 1 << 16;
static uint8_t mem[MEM];

extern "C" unsigned long long tb_mem_read(unsigned long long a) {
    uint64_t v = 0; a %= MEM; memcpy(&v, mem + a, 8); return v;
}
extern "C" void tb_mem_write(unsigned long long a, unsigned long long d, unsigned char strb) {
    a %= MEM;
    for (int b = 0; b < 8; b++) if (strb >> b & 1) mem[a + b] = (uint8_t)(d >> (8 * b));
}

static Vtb_keccak *t;
static uint16_t slots[32][256];
static uint64_t cyc;

static int gnt_mode;   // 0: memory port always granted, 1: granted at random
static void tick() {
    t->mem_gnt_i = gnt_mode ? (rand() % 5 < 3) : 1;
    t->clk_i = 0; t->eval();
    if (t->mem_en_o && t->mem_we_o && t->mem_gnt_i) {   // capture poly memory row writes
        unsigned s = t->mem_addr_o >> 5, r = t->mem_addr_o & 31;
        for (int l = 0; l < 8; l++) {       // 8 coefficients of 12 bits in a 96-bit row
            unsigned b = 12 * l;
            uint64_t w = t->mem_wdata_o[b / 32] |
                         (b / 32 < 2 ? (uint64_t)t->mem_wdata_o[b / 32 + 1] << 32 : 0);
            slots[s][8 * r + l] = (w >> (b % 32)) & 0xFFF;
        }
    }
    t->clk_i = 1; t->eval(); cyc++;
}

static uint64_t run(int op, uint64_t addr = 0, uint32_t len = 0, int mode = 0, int slot = 0, int i0 = 0, int i1 = 0) {
    t->op_i = op; t->addr_i = addr; t->len_i = len; t->mode_i = mode; t->slot_i = slot;
    t->imm0_i = i0; t->imm1_i = i1;
    t->start_i = 1; tick(); t->start_i = 0;
    uint64_t c0 = cyc;
    while (!t->done_o) { tick(); if (cyc - c0 > 200000) { printf("timeout op %d\n", op); exit(2); } }
    tick();
    return cyc - c0;
}

static int fails;
static void check(bool ok, const char *what, int a, int b) {
    if (!ok) { if (fails < 20) printf("FAIL %s (%d, %d)\n", what, a, b); fails++; }
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    t = new Vtb_keccak;
    std::mt19937 g(7);
    t->rst_ni = 0; tick(); tick(); t->rst_ni = 1; tick();
    for (int i = 0; i < (int)MEM; i++) mem[i] = g();
    uint64_t cg = 0, cn = 0;

    for (int stall = 0; stall < 2; stall++) {
        t->stall_i = stall;
        gnt_mode = stall;   // the second pass also withholds the memory port at random
        // ---- hashes, all modes, lengths around the rates, any alignment
        static const int lens[] = {0, 1, 7, 8, 33, 71, 72, 73, 135, 136, 137, 167, 168, 169, 300, 1184};
        for (int mode = 0; mode < 4; mode++)
            for (int li = 0; li < 16; li++) {
                int len = lens[li], ia = 1024 + g() % 8, oa = 8192 + g() % 8;
                int olen = (mode == 0) ? 32 : (mode == 1) ? 64 : 200 + g() % 200;
                uint8_t exp[512];
                ref_hash(mode, exp, olen, mem + ia, len);
                run(4 - 4, 0, 0, mode);                       // KINIT
                if (len) run(1, ia, len);                      // KABSORB
                run(2, oa, olen);                              // KSQUEEZE
                check(!memcmp(exp, mem + oa, olen), "hash", mode, len);
            }
        // ---- GENA
        for (int k = 0; k < 20; k++) {
            int ra = 2048 + 40 * k + (k % 8), j = g() % 3, i = g() % 3, s = g() % 32;
            uint16_t exp[256];
            ref_gena(exp, mem + ra, j, i);
            memset(slots[s], 0xFF, sizeof slots[s]);
            cg = run(3, ra, 0, 0, s, j, i);
            int bad = 0, first = -1;
            for (int c = 0; c < 256; c++) if (slots[s][c] != exp[c]) { bad++; if (first < 0) first = c; }
            if (bad && getenv("TB_DUMP")) {
                printf("  GENA k=%d rho@%d j=%d i=%d slot=%d:", k, ra, j, i, s);
                for (int c = 0; c < 256; c++) if (slots[s][c] != exp[c]) printf(" [%d]%u/%u", c, slots[s][c], exp[c]);
                printf("\n");
            }
            if (bad && fails < 3) printf("  GENA coef %d got %u expected %u\n", first, slots[s][first], exp[first]);
            check(bad == 0, "GENA", k, bad);
        }
        // ---- NOISE
        for (int eta = 2; eta <= 3; eta++)
            for (int n = 0; n < 8; n++) {
                int sa = 4096 + 40 * n + (n % 8), s = g() % 32;
                uint16_t exp[256];
                ref_noise(exp, mem + sa, n, eta);
                memset(slots[s], 0xFF, sizeof slots[s]);
                cn = run(4, sa, 0, 0, s, n, eta);
                int bad = 0, first = -1;
                for (int c = 0; c < 256; c++) if (slots[s][c] != exp[c]) { bad++; if (first < 0) first = c; }
                if (bad && fails < 3) printf("  NOISE coef %d got %u expected %u\n", first, slots[s][first], exp[first]);
                check(bad == 0, "NOISE eta/nonce", eta, n);
            }
        printf("cycles (%s): GENA %lu NOISE %lu\n",
               stall ? "AXI stalls, memory port 60 %" : "no stalls", cg, cn);
    }
    printf(fails ? "keccak unit test: FAILED (%d)\n" : "keccak unit test: PASSED\n", fails);
    delete t;
    return fails != 0;
}
