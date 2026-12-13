/* Times each ML-KEM kernel in isolation and weights it by its call count per KeyGen+Encaps+Decaps. */
#include "mlkem.c"   /* built with -I pointing at mlkem_c */
#include <stdio.h>
#include <time.h>
static double now(void){ struct timespec t; clock_gettime(CLOCK_MONOTONIC,&t); return t.tv_sec*1e9+t.tv_nsec; }
#define TIME(name, calls, body) do{ int R=20000; double t0=now(); for(int i=0;i<R;i++){ body; __asm__ volatile("":::"memory"); } \
  double ns=(now()-t0)/R; printf("%-14s %8.0f ns/call x %6.1f calls = %9.0f ns\n", name, ns, (double)(calls), ns*(calls)); tot+=ns*(calls);}while(0)
int main(void){
  init_tables(); double tot=0; uint64_t st[25]={1}; poly p,q,r; uint8_t buf[256]={3}, out[960];
  for(int i=0;i<256;i++){p.c[i]=i*7%Q;q.c[i]=i*13%Q;}
  uint8_t rho[32]={9}, s[32]={5};
  TIME("keccak_f1600", 42051/300.0, keccak_f1600(st));
  TIME("ntt",          4500/300.0,  ntt(&p));
  TIME("invntt",       2700/300.0,  invntt(&p));
  TIME("basemul_acc", 10800/300.0,  basemul_acc(&r,&p,&q));
  TIME("cbd",          6000/300.0,  cbd(&p,buf,2));
  TIME("encode",       4500/300.0,  encode(out,&p,12));
  TIME("decode",       5400/300.0,  decode(&p,out,12));
  TIME("poly_add",     3900/300.0,  poly_add(&r,&p,&q));
  TIME("compress",   691200/300.0,  buf[0]^=compress(p.c[buf[0]],10));
  TIME("decompress", 460800/300.0,  buf[1]^=decompress(buf[1],10));
  printf("sum of kernels %.0f ns\n", tot);
  static uint8_t pk[MLKEM_PK_BYTES], sk[MLKEM_SK_BYTES], ct[MLKEM_CT_BYTES]; uint8_t a[32],b[32];
  int R=2000; double t0=now(); for(int i=0;i<R;i++){ mlkem_keygen(pk,sk); mlkem_encaps(ct,a,pk); mlkem_decaps(b,ct,sk);} 
  printf("full KeyGen+Encaps+Decaps %.0f ns\n", (now()-t0)/R);
  (void)rho;(void)s; return 0; }
