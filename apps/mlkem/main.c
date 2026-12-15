// main.c -- ML-KEM-768 (FIPS 203) KeyGen, Encaps and Decaps running on CVA6 + Ara
// with the PQC functional unit in every lane.
//
// The scalar core (CVA6) only sequences the algorithm, builds the small hash
// inputs and checks results; all the heavy work (SHA-3/SHAKE, NTT, basemul,
// sampling, compression, the constant-time verify) is done by VPQC vector
// instructions on the vector unit (see vpqc.h for the encoding and data
// layout). The program is the same sequence the lane-level testbench runs,
// and the results are compared with a NIST KAT vector (vec.h).
//
// Build:  python3 tools/gen_vec.py <kat_vec_N.txt> > vec.h
//         make -C apps bin/mlkem config=pqc
// Run:    make -C hardware simv app=mlkem config=pqc buildpath=build_pqc

#include <stdint.h>
#include <string.h>

#include "printf.h"
#include "runtime.h"
#include "vpqc.h"

#ifdef VEC_HEADER
#include VEC_HEADER
#else
#include "vec.h"
#endif

// Working memory, laid out like the lane-level testbench (byte addresses).
#define M_SCR   0        // hash input scratch (<= 1200 B)
#define M_SCR2  2048     // z || ct scratch
#define M_XOFB  4096     // 840 B
#define M_PRFB  5120     // 128 B
#define M_GB    5376     // 64 B, G output
#define M_HB    5504     // 32 B
#define M_MPB   5632     // 32 B, m'
#define M_RKB   5760     // 32 B reject key + 8 B fail word
#define M_KPB   5888     // 32 B k' + 8 B pad
#define M_SSB   6016     // 32 B
#define M_ABASE 16384    // 9 polynomials (+ counter slack)
#define M_NBASE 24576    // 7 noise polynomials
#define M_SNB   32768    // NTT(s), 3 polynomials
#define M_ENB   36864    // NTT(e), 3 polynomials
#define M_T1    40960
#define M_T2    41984
#define M_T3    43008
#define M_PKPV  45056    // 3 polynomials
#define M_KB    49152    // frommsg polynomial
#define M_SPN   50176    // 3 polynomials
#define M_BRAW  54272    // 3 polynomials
#define M_VRAW  58368
#define M_BADD  59392    // 3 polynomials
#define M_VADD  63488
#define M_SKPV  70656
#define M_BVEC  74752
#define M_VPOLY 78848
#define M_BNB   79872
#define M_KG_D  100000
#define M_KG_Z  100064
#define M_PK_O  101000   // 1184 B
#define M_SK_O  103000   // 2400 B
#define M_M_IN  106000
#define M_CT_E  107000   // Encaps ciphertext (1088 B)
#define M_SS_E  108400
#define M_CT_IN 109000   // Decaps ciphertext input (1088 B)
#define M_CT_CMP 110400
#define M_SS_D  111800
#define M_FAILW 112000

// crt0 jumps here on a trap (e.g. an illegal instruction). Report where, then
// finish with the cause as the exit code.
extern volatile uint64_t eoc_address_reg;
void mtvec_handler(void) {
  uint64_t cause, epc, tval;
  asm volatile("csrr %0, mcause" : "=r"(cause));
  asm volatile("csrr %0, mepc" : "=r"(epc));
  asm volatile("csrr %0, mtval" : "=r"(tval));
  printf("TRAP: mcause=%d mepc=0x%x mtval=0x%x\n", (int)cause, (unsigned)epc, (unsigned)tval);
  eoc_address_reg = cause;
  for (;;) {}
}

// Phase markers: addi x0, x0, N has no effect but shows up in the instruction trace.
#define MARK(n) asm volatile("addi x0, x0, " #n)

static int ctr_fails;

#define VOP(op, a, b, d) vpqc_op((op), (a), (b), (d))

// Rejection sampling leaves its accepted-coefficient count just past the polynomial.
static void check_ctr(int poly) {
  uint8_t c[2];
  l_get(c, poly + 512, 2);
  if ((c[0] | (c[1] << 8)) != 256) ctr_fails++;
}

static void prog_keygen(void) {
  l_copy(M_SCR, M_KG_D, 32); l_set8(M_SCR + 32, 3);
  VOP(OP_SHA3_512_33, M_SCR, 0, M_GB);               // rho = GB[0..31], sigma = GB[32..63]
  for (int i = 0; i < 3; i++)
    for (int j = 0; j < 3; j++) {
      l_copy(M_SCR, M_GB, 32); l_set8(M_SCR + 32, j); l_set8(M_SCR + 33, i);
      VOP(OP_SHAKE128_XOF, M_SCR, 0, M_XOFB);
      VOP(OP_REJ, M_XOFB, 0, M_ABASE + (3 * i + j) * 512);
      check_ctr(M_ABASE + (3 * i + j) * 512);
    }
  for (int n = 0; n < 6; n++) {
    l_copy(M_SCR, M_GB + 32, 32); l_set8(M_SCR + 32, n);
    VOP(OP_SHAKE256_PRF, M_SCR, 0, M_PRFB);
    VOP(OP_CBD2, M_PRFB, 0, M_NBASE + n * 512);
  }
  for (int i = 0; i < 3; i++) {
    VOP(OP_NTT, M_NBASE + i * 512, 0, M_T1);
    VOP(OP_REDUCE, M_T1, 0, M_SNB + i * 512);
    VOP(OP_NTT, M_NBASE + (3 + i) * 512, 0, M_T1);
    VOP(OP_REDUCE, M_T1, 0, M_ENB + i * 512);
  }
  for (int i = 0; i < 3; i++) {
    VOP(OP_BASEMUL_ACC, M_ABASE + 3 * i * 512, M_SNB, M_T1);
    VOP(OP_TOMONT, M_T1, 0, M_T2);
    VOP(OP_PADD, M_T2, M_ENB + i * 512, M_T3);
    VOP(OP_REDUCE, M_T3, 0, M_PKPV + i * 512);
  }
  VOP(OP_TOBYTES, M_SNB, 0, M_SK_O);                  // sk[0..1151] = tobytes(NTT(s))
  VOP(OP_TOBYTES, M_PKPV, 0, M_PK_O);                 // pk[0..1151]
  l_copy(M_PK_O + 1152, M_GB, 32);        // pk[1152..1183] = rho
  l_copy(M_SK_O + 1152, M_PK_O, 1184);
  VOP(OP_SHA3_256_PK, M_PK_O, 0, M_SK_O + 2336);      // H(pk)
  l_copy(M_SK_O + 2368, M_KG_Z, 32);
}

// IND-CPA encryption: pk at pk_a, message at m_a, coins at c_a -> ciphertext at ct_a (1088 B).
static void prog_indcpa_enc(int pk_a, int m_a, int c_a, int ct_a) {
  VOP(OP_FROMBYTES, pk_a, 0, M_PKPV);
  VOP(OP_FROMMSG, m_a, 0, M_KB);
  for (int i = 0; i < 3; i++)
    for (int j = 0; j < 3; j++) {
      l_copy(M_SCR, pk_a + 1152, 32); l_set8(M_SCR + 32, i); l_set8(M_SCR + 33, j);
      VOP(OP_SHAKE128_XOF, M_SCR, 0, M_XOFB);
      VOP(OP_REJ, M_XOFB, 0, M_ABASE + (3 * i + j) * 512);
      check_ctr(M_ABASE + (3 * i + j) * 512);
    }
  for (int n = 0; n < 7; n++) {
    l_copy(M_SCR, c_a, 32); l_set8(M_SCR + 32, n);
    VOP(OP_SHAKE256_PRF, M_SCR, 0, M_PRFB);
    VOP(OP_CBD2, M_PRFB, 0, M_NBASE + n * 512);
  }
  for (int i = 0; i < 3; i++) {
    VOP(OP_NTT, M_NBASE + i * 512, 0, M_T1);
    VOP(OP_REDUCE, M_T1, 0, M_SPN + i * 512);
  }
  for (int i = 0; i < 3; i++) VOP(OP_BASEMUL_ACC, M_ABASE + 3 * i * 512, M_SPN, M_BRAW + i * 512);
  VOP(OP_BASEMUL_ACC, M_PKPV, M_SPN, M_VRAW);
  for (int i = 0; i < 3; i++) {
    VOP(OP_INVNTT, M_BRAW + i * 512, 0, M_T1);
    VOP(OP_PADD, M_T1, M_NBASE + (3 + i) * 512, M_T2);
    VOP(OP_REDUCE, M_T2, 0, M_BADD + i * 512);
  }
  VOP(OP_INVNTT, M_VRAW, 0, M_T1);
  VOP(OP_PADD, M_T1, M_NBASE + 6 * 512, M_T2);
  VOP(OP_PADD, M_T2, M_KB, M_T3);
  VOP(OP_REDUCE, M_T3, 0, M_VADD);
  VOP(OP_PVCOMP, M_BADD, 0, ct_a);                    // 960 B
  VOP(OP_PCOMP, M_VADD, 0, ct_a + 960);               // 128 B
}

static void prog_encaps(void) {
  VOP(OP_SHA3_256_PK, M_PK_O, 0, M_HB);
  l_copy(M_SCR, M_M_IN, 32); l_copy(M_SCR + 32, M_HB, 32);
  VOP(OP_SHA3_512_64, M_SCR, 0, M_GB);                // (K, r) = G(m || H(pk))
  l_copy(M_SS_E, M_GB, 32);
  prog_indcpa_enc(M_PK_O, M_M_IN, M_GB + 32, M_CT_E);
}

static void prog_decaps(void) {
  VOP(OP_FROMBYTES, M_SK_O, 0, M_SKPV);
  VOP(OP_PVDECOMP, M_CT_IN, 0, M_BVEC);
  VOP(OP_PDECOMP, M_CT_IN + 960, 0, M_VPOLY);
  for (int i = 0; i < 3; i++) {
    VOP(OP_NTT, M_BVEC + i * 512, 0, M_T1);
    VOP(OP_REDUCE, M_T1, 0, M_BNB + i * 512);
  }
  VOP(OP_BASEMUL_ACC, M_SKPV, M_BNB, M_T1);
  VOP(OP_INVNTT, M_T1, 0, M_T2);
  VOP(OP_PSUB, M_VPOLY, M_T2, M_T3);
  VOP(OP_REDUCE, M_T3, 0, M_T1);
  VOP(OP_TOMSG, M_T1, 0, M_MPB);                      // m'
  l_copy(M_SCR, M_MPB, 32); l_copy(M_SCR + 32, M_SK_O + 2336, 32);
  VOP(OP_SHA3_512_64, M_SCR, 0, M_GB);                // (K', r') = G(m' || h)
  prog_indcpa_enc(M_SK_O + 1152, M_MPB, M_GB + 32, M_CT_CMP);
  VOP(OP_CTVERIFY, M_CT_IN, M_CT_CMP, M_FAILW);
  l_copy(M_SCR2, M_SK_O + 2368, 32); l_copy(M_SCR2 + 32, M_CT_IN, 1088);
  VOP(OP_SHAKE256_RK, M_SCR2, 0, M_RKB);
  l_copy(M_RKB + 32, M_FAILW, 8);         // reject key (32 B) || fail word
  l_copy(M_KPB, M_GB, 32); l_zero(M_KPB + 32, 8);
  VOP(OP_CMOV, M_RKB, M_KPB, M_SSB);                  // K' if the ciphertext matched, else the reject key
  l_copy(M_SS_D, M_SSB, 32);
}

static int errs;
static uint8_t chk_buf[2400];
// Compare an object in working memory with the expected bytes.
static void check(const char *what, int addr, const unsigned char *want, int n) {
  int bad = 0;
  l_get(chk_buf, addr, n);
  for (int i = 0; i < n; i++) bad += (chk_buf[i] != want[i]);
  if (bad) { errs++; printf("%s: %d byte mismatches\n", what, bad); }
  else printf("%s: byte-exact vs NIST KAT\n", what);
}

// Print an object as hex (first `show` bytes of its `n` bytes), so a
// simulation log shows the actual inputs and outputs of each operation.
static void dump(const char *what, int addr, int n, int show) {
  l_get(chk_buf, addr, n);
  printf("  %-10s (%4d B): ", what, n);
  for (int i = 0; i < show && i < n; i++) printf("%02x", chk_buf[i]);
  printf(show < n ? " ...\n" : "\n");
}

int main(void) {
  // Each phase is timed on its own: the correctness checks print over the
  // slow serial port and are kept outside every timed window.
  int64_t c_keygen, c_encaps, c_decaps, c_decaps_bad, t;

  printf("vector %s\n", KAT_NAME);
  l_put(M_KG_D, KAT_COINS, 32);
  l_put(M_KG_Z, KAT_COINS + 32, 32);
  t = get_cycle_count();
  MARK(2000);
  prog_keygen();
  MARK(2001);
  c_keygen = get_cycle_count() - t;
  printf("KeyGen   input  -> output\n");
  dump("d", M_KG_D, 32, 32);
  dump("z", M_KG_Z, 32, 32);
  dump("pk", M_PK_O, 1184, 32);
  dump("sk", M_SK_O, 2400, 32);
  check("KeyGen pk (1184 B)", M_PK_O, KAT_PK, 1184);
  check("KeyGen sk (2400 B)", M_SK_O, KAT_SK, 2400);

  l_put(M_M_IN, KAT_M, 32);
  t = get_cycle_count();
  MARK(2002);
  prog_encaps();
  MARK(2003);
  c_encaps = get_cycle_count() - t;
  printf("Encaps   input  -> output\n");
  dump("m", M_M_IN, 32, 32);
  dump("ct", M_CT_E, 1088, 32);
  dump("ss", M_SS_E, 32, 32);
  check("Encaps ct (1088 B)", M_CT_E, KAT_CT, 1088);
  check("Encaps ss (32 B)", M_SS_E, KAT_SS, 32);

  l_copy(M_CT_IN, M_CT_E, 1088);
  t = get_cycle_count();
  MARK(2004);
  prog_decaps();
  MARK(2005);
  c_decaps = get_cycle_count() - t;
  printf("Decaps   input (sk, ct above) -> output\n");
  dump("ss", M_SS_D, 32, 32);
  check("Decaps(valid) ss", M_SS_D, KAT_SSDEC, 32);
  {
    uint8_t x[32], y[32];
    l_get(x, M_SS_D, 32); l_get(y, M_SS_E, 32);
    if (memcmp(x, y, 32)) { errs++; printf("Decaps ss != Encaps ss\n"); } else
    printf("Decaps ss == Encaps ss (round trip closes)\n");
  }

  l_put(M_CT_IN, KAT_CTBAD, 1088);
  prog_decaps();
  check("Decaps(tampered b) -> reject key", M_SS_D, KAT_SSBAD, 32);
  l_put(M_CT_IN, KAT_CTBAD2, 1088);
  t = get_cycle_count();
  MARK(2006);
  prog_decaps();
  MARK(2007);
  c_decaps_bad = get_cycle_count() - t;
  check("Decaps(tampered v) -> reject key", M_SS_D, KAT_SSBAD2, 32);

  if (ctr_fails) { errs++; printf("rejection sampling count != 256 in %d polynomials\n", ctr_fails); }
  printf("CYCLES keygen %d encaps %d decaps %d decaps_tampered %d\n",
         (int)c_keygen, (int)c_encaps, (int)c_decaps, (int)c_decaps_bad);
#ifdef PROFILE
  {
    // Cycles in the vector part (load + instruction + store) by operation
    for (int o = 0; o < NUM_OPS; o++)
      if (prof_n[o]) printf("PROFILE op %d n %d vec_cycles %d\n", o, (int)prof_n[o], (int)prof_vec[o]);
  }
#endif
  if (errs == 0) printf("RESULT: ML-KEM-768 on Ara PASS\n");
  else printf("RESULT: ML-KEM-768 on Ara FAIL (%d problems)\n", errs);
  return errs;
}
