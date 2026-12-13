// main.c -- the portable C ML-KEM (mlkem_c/mlkem.c) running on the CVA6 scalar core.
//
// This is the software-only baseline for the VPQC work: same algorithm, same NIST
// vector, no vector instructions. Cycles come from the CVA6 cycle CSR. Build twice:
//   plain      : make -C apps bin/mlkem_sw config=pqc
//   attributed : make -C apps bin/mlkem_sw config=pqc ENV_DEFINES=-DSW_NOINLINE   (hot functions kept
//                as symbols so a retirement trace can be split by function)
//   profiled   : make -C apps bin/mlkem_sw config=pqc ENV_DEFINES=-DSW_PROFILE
// The profiled build charges each hot function's own cycles (callees excluded) to a
// bucket; its totals run a little higher than the plain build because of the counters.

#include <stdint.h>
#include <string.h>

#include "printf.h"
#include "runtime.h"

#ifdef SW_PROFILE
#define MLKEM_PROFILE
#endif
#ifdef SW_NOINLINE
#define MLKEM_NOINLINE
#endif
#define MLKEM_NO_OS_RNG
#include "../../../mlkem_c/mlkem.c"

#include "../mlkem/vec.h"

static uint8_t pk[MLKEM_PK_BYTES], sk[MLKEM_SK_BYTES], ct[MLKEM_CT_BYTES], ss[32], ss2[32], ss3[32];
static int errs;

#ifdef SW_PROFILE
static uint64_t saved_cyc[4][P_N], saved_calls[4][P_N];
static void save(int ph) {
  for (int i = 0; i < P_N; i++) { saved_cyc[ph][i] = mlkem_prof_cyc[i]; saved_calls[ph][i] = mlkem_prof_calls[i]; }
}
#define PHASE_BEGIN() mlkem_prof_reset()
#define PHASE_END(ph) save(ph)
#else
#define PHASE_BEGIN() ((void)0)
#define PHASE_END(ph) ((void)0)
#endif

static void check(const char *what, const uint8_t *got, const unsigned char *want, int n) {
  if (memcmp(got, want, n)) { errs++; printf("%s: MISMATCH\n", what); }
  else printf("%s: byte-exact vs NIST KAT\n", what);
}

int main(void) {
  int64_t t, c_kg, c_en, c_de, c_bad;
  printf("vector %s\n", KAT_NAME);

  PHASE_BEGIN(); t = get_cycle_count();
  mlkem_keygen_derand(pk, sk, KAT_COINS, KAT_COINS + 32);
  c_kg = get_cycle_count() - t; PHASE_END(0);

  PHASE_BEGIN(); t = get_cycle_count();
  int r = mlkem_encaps_derand(ct, ss, pk, KAT_M);
  c_en = get_cycle_count() - t; PHASE_END(1);

  PHASE_BEGIN(); t = get_cycle_count();
  mlkem_decaps(ss2, ct, sk);
  c_de = get_cycle_count() - t; PHASE_END(2);

  PHASE_BEGIN(); t = get_cycle_count();
  mlkem_decaps(ss3, KAT_CTBAD, sk);
  c_bad = get_cycle_count() - t; PHASE_END(3);

  check("KeyGen pk", pk, KAT_PK, 1184);
  check("KeyGen sk", sk, KAT_SK, 2400);
  if (r) { errs++; printf("encaps returned %d\n", r); }
  check("Encaps ct", ct, KAT_CT, 1088);
  check("Encaps ss", ss, KAT_SS, 32);
  check("Decaps(valid) ss", ss2, KAT_SSDEC, 32);
  check("Decaps(tampered) ss", ss3, KAT_SSBAD, 32);

  printf("CYCLES keygen %d encaps %d decaps %d decaps_tampered %d\n",
         (int)c_kg, (int)c_en, (int)c_de, (int)c_bad);
#ifdef SW_PROFILE
  static const char *nm[] = {"top", "keccak_f1600", "sponge_io", "sample_ntt", "cbd", "ntt", "invntt",
                             "basemul_acc", "encode", "decode", "pke_glue"};
  for (int ph = 0; ph < 3; ph++)
    for (int i = 0; i < P_N; i++)
      printf("PROF %s %s calls %d cycles %d\n", ph == 0 ? "keygen" : ph == 1 ? "encaps" : "decaps",
             nm[i], (int)saved_calls[ph][i], (int)saved_cyc[ph][i]);
#endif
  if (errs == 0) printf("RESULT: ML-KEM-768 software on CVA6 PASS\n");
  else printf("RESULT: ML-KEM-768 software on CVA6 FAIL (%d problems)\n", errs);
  return errs;
}
