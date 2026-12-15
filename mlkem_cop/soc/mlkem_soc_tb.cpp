// Verilator driver of the ML-KEM SoC (mlkem_soc_top): clock, reset, and an
// optional trace window: SAIF switching activity for Vivado's report_power, or
// an FST waveform when the model is built with WAVE=1 (build_soc_model.sh).
// The program comes preloaded in the SoC memory (InitFile); the UART output is
// printed by the RTL. The run ends when the program writes tohost ($finish in
// mlkem_soc_top) or after MAX_CYCLES.
//
// Environment:
//   MAX_CYCLES      cycle limit (default 5,000,000)
//   SAIF_FILE       trace output (none without it): SAIF, or FST in a WAVE=1 model
//   SAIF_START      first cycle of the window, counted from the release of reset
//                   (the cycle count rdcycle returns, give or take the reset
//                   synchroniser)
//   SAIF_END        last cycle of the window
//   SAIF_PERIOD_PS  clock period for the SAIF time stamps (default 40000 = 25 MHz)
// SAIF time stamps start at 0 with the window, so its DURATION is the window
// length in real time at that period.

#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <memory>
#include "verilated.h"
#ifdef WAVE_FST
#include "verilated_fst_c.h"
typedef VerilatedFstC TraceT;
#else
#include "verilated_saif_c.h"
typedef VerilatedSaifC TraceT;
#endif
#include "Vmlkem_soc_top.h"

static uint64_t env_u64(const char* name, uint64_t dflt) {
  const char* v = getenv(name);
  return v ? strtoull(v, nullptr, 0) : dflt;
}

int main(int argc, char** argv) {
  const std::unique_ptr<VerilatedContext> ctx{new VerilatedContext};
  ctx->commandArgs(argc, argv);
  const std::unique_ptr<Vmlkem_soc_top> top{new Vmlkem_soc_top{ctx.get()}};

  const uint64_t max_cycles = env_u64("MAX_CYCLES", 5000000);
  const char* saif_file = getenv("SAIF_FILE");
  const uint64_t w_start = env_u64("SAIF_START", 0);
  const uint64_t w_end = env_u64("SAIF_END", ~0ull);
  const uint64_t period_ps = env_u64("SAIF_PERIOD_PS", 40000);

  // Model time unit 10^prec s; ticks of it per clock period.
  uint64_t unit_ps = 1;
  for (int p = ctx->timeprecision(); p > -12; p--) unit_ps *= 10;
  const uint64_t ticks = period_ps / unit_ps;

  std::unique_ptr<TraceT> saif;
  if (saif_file) {
    ctx->traceEverOn(true);
    saif.reset(new TraceT);
    top->trace(saif.get(), 99);
    fprintf(stderr, "[tb] SAIF cycles %llu..%llu -> %s, period %llu ps\n",
            (unsigned long long)w_start, (unsigned long long)w_end, saif_file,
            (unsigned long long)period_ps);
  }
  bool saif_on = false, saif_done = (saif_file == nullptr);

  // Reset for 10 cycles.
  top->rst_ni = 0;
  for (int i = 0; i < 10; i++) {
    top->clk_i = 0; top->eval();
    top->clk_i = 1; top->eval();
  }
  top->rst_ni = 1;

  uint64_t cyc = 0;
  for (; cyc < max_cycles && !ctx->gotFinish(); cyc++) {
    if (!saif_done && !saif_on && cyc >= w_start) { saif->open(saif_file); saif_on = true; }
    if (saif_on && cyc > w_end) {
      saif->close(); saif_on = false; saif_done = true;
      fprintf(stderr, "[tb] SAIF window closed at cycle %llu\n", (unsigned long long)cyc);
    }
    const uint64_t t = saif_on ? (cyc - w_start) * ticks : 0;
    top->clk_i = 0; top->eval();
    if (saif_on) saif->dump(t);
    top->clk_i = 1; top->eval();
    if (saif_on) saif->dump(t + ticks / 2);
  }
  if (saif_on) { saif->close(); fprintf(stderr, "[tb] SAIF closed at end of run\n"); }
  top->final();
  fprintf(stderr, "[tb] %s after %llu cycles\n", ctx->gotFinish() ? "finished" : "CYCLE LIMIT",
          (unsigned long long)cyc);
  return ctx->gotFinish() ? 0 : 1;
}
