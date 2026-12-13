// pqc_config.vh -- build-time performance configuration of the Kyber /
// ML-KEM-768 functional unit (vfu_pqc) and its primitive blocks.
//
// Every knob changes latency and area and leaves the computed results
// bit-identical. Override any of them on the tool command line, e.g.
//   +define+PQC_NTT_BF=8 +define+PQC_KECCAK_R=4   (Verilator / Icarus -D)
//
// The defaults below are the recommended configuration (see
// PQC_OPTIMIZATION.md): every option that is faster without costing more
// area than it saves, NTT parallelism at the point of diminishing returns,
// and no Keccak unrolling. The original fully serial datapath is
//   +define+PQC_NTT_BF=1 +define+PQC_KECCAK_R=1 +define+PQC_BM_G=0
//   +define+PQC_STREAM=0 +define+PQC_PACK=0 +define+PQC_COMPRESS=0

`ifndef PQC_CONFIG_VH
`define PQC_CONFIG_VH

// Butterflies per cycle in ntt_fwd / ntt_inv (power of two, 1..128).
// Also the number of coefficients scaled per cycle in ntt_inv's final
// pass. Cost: NBF Montgomery multipliers per NTT block (2*NBF in ntt_inv).
`ifndef PQC_NTT_BF
`define PQC_NTT_BF 16
`endif

// Keccak-f[1600] rounds evaluated per cycle (a divisor of 24:
// 1, 2, 3, 4, 6, 8, 12, 24). Cost: PQC_KECCAK_R chained round
// datapaths per permutation core; longer combinational path.
`ifndef PQC_KECCAK_R
`define PQC_KECCAK_R 1
`endif

// polyvec_basemul_acc parallelism.
//   0 : one 4-coefficient group of one polynomial pair per cycle, then a
//       separate 256-cycle Barrett pass (10 multipliers).
//   G : G groups per cycle with all K=3 polynomial pairs evaluated
//       together and the final Barrett reduction fused into the same
//       cycle (power of two, 1..64; 30*G multipliers + 4*G reducers).
`ifndef PQC_BM_G
`define PQC_BM_G 1
`endif

// 1: VPQC_REDUCE / TOMONT / PADD / PSUB stream through vfu_pqc one 64-bit
//    word (4 coefficients) per cycle, overlapping operand read, compute
//    and write-back. 0: they use the gather -> compute -> scatter path.
`ifndef PQC_STREAM
`define PQC_STREAM 1
`endif

// 1: the wiring-only packing and sampling blocks (polyvec_tobytes,
//    polyvec_frombytes, poly_cbd_eta2, poly_frommsg) evaluate all
//    coefficient groups in one cycle. These are bit rearrangements, so the
//    parallel form is also the smaller one.
// 0: they walk the polynomial one group per cycle.
// rej_uniform keeps its fixed 4 groups/cycle in both cases: its output
// must stay in order, so widening it needs a larger prefix-sum compaction.
`ifndef PQC_PACK
`define PQC_PACK 1
`endif

// 1: the arithmetic packing blocks (polyvec_compress / decompress,
//    poly_compress / decompress, poly_tomsg) evaluate all coefficients in
//    one cycle. Each coefficient needs a constant multiply, so this costs
//    hundreds to thousands of DSP multipliers for about 2.5% fewer cycles.
// 0: one group per cycle.
`ifndef PQC_COMPRESS
`define PQC_COMPRESS 0
`endif

// Stand-alone instructions VPQC_KECCAKPERM and VPQC_POLYMUL.
// 1: built (the lane-level op tests use them).
// 0: not built; the instructions complete at once with a zero result. The
//    ML-KEM program does not use them and each lane's unit shrinks by about
//    a quarter, which is what lets the whole Ara fit one large FPGA.
`ifndef PQC_STANDALONE_OPS
`define PQC_STANDALONE_OPS 1
`endif

`endif
