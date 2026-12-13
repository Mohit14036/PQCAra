// Polynomial unit of the ML-KEM co-processor: NTT, INTT, BASEMUL, PADD, PSUB.
//
//   NTT     dst        in place, FIPS 203 Algorithm 9  (ntt() in mlkem.c)
//   INTT    dst        in place, FIPS 203 Algorithm 10 including the final
//                      multiplication by 128^-1 = 3303 (invntt() in mlkem.c)
//   BASEMUL dst, sa, sb, acc
//                      dst = (acc ? dst : 0) + sa o sb in the NTT domain,
//                      Algorithms 11 and 12 (basemul_acc() in mlkem.c)
//   PADD    dst, sa, sb  dst = sa + sb mod q (poly_add() in mlkem.c)
//   PSUB    dst, sa, sb  dst = sa - sb mod q (poly_sub() in mlkem.c)
//
// Every result equals the C code bit for bit, including NTT inputs up to 4095.
//
// The unit drives the four raw ports of the banked poly memory (two even-word
// and two odd-word ports). A memory word holds coefficients {2i+1, 2i}.
//
// Schedule. Every operation starts one step in each even cycle (ph_q = 0), in
// which it reads four words. Odd cycles are for writing results of earlier
// steps, so the pipeline latency from read to write is odd: 9 cycles, or 17 for
// BASEMUL, which passes the multipliers twice. In the comments and signal names
// below, a number n means "valid n cycles after the read of its step".
//
// NTT/INTT. Layer m (m = 0..6) has len = 128 >> m and its butterfly pairs
// (j, j+len), (j+1, j+1+len) live in words wa and wb = wa + 64 >> m. One step
// handles the word pairs p0 = 2s and p1 = 2s+1 (4 butterflies); a layer has 32
// steps.
//   m <= 5: pair p0 is (even wa, even wb) and p1 the next odd words, same zeta:
//           bank 0 a/b = p0, bank 1 a/b = p1.
//   m  = 6: wb = wa + 1, so p0 = words (4s, 4s+1), p1 = (4s+2, 4s+3), two zetas:
//           bank 0 a/b = the wa words, bank 1 a/b = the wb words.
// Layers follow each other without a gap. Step s of a layer needs results of
// the previous layer up to step s + 16 at most; they were written at cycle
// 2(s + 16) + 9 of that layer, before this read at cycle 64 + 2s.
// INTT folds the final multiplication by 3303 into its last layer (m = 0,
// zeta index 1): p[j] = (a + b) * 3303, p[j+len] = (Z[1] * 3303) * (b - a),
// both mod q, which is equal to the C code's separate pass.
//
// BASEMUL. One step is the words 2w (bank 0) and 2w+1 (bank 1). First pass of
// the multipliers: a0*b0, a1*b1, a0*b1, a1*b0; second pass: (a1*b1) * Z2. The
// first passes use the multiplier inputs in odd cycles, the second in even ones.
// dst is read (port a) and written (port b) in odd cycles.

module mlkem_cop_poly
  import mlkem_cop_pkg::*;
(
    input  logic       clk_i,
    input  logic       rst_ni,
    input  logic       start_i,
    input  logic [2:0] op_i,     // 0 NTT, 1 INTT, 2 BASEMUL, 3 PADD, 4 PSUB
    input  slot_t      dst_i,
    input  slot_t      sa_i,
    input  slot_t      sb_i,
    input  logic       acc_i,
    output logic       done_o,
    // raw ports of the banked poly memory, [bank][port]
    output logic       mem_en_o   [2][2],
    output logic       mem_we_o   [2][2],
    output bank_addr_t mem_addr_o [2][2],
    output mem_data_t  mem_wdata_o[2][2],
    input  mem_data_t  mem_rdata_i[2][2]
);

  // Z[i]  = 17^brv7(i) mod q        (NTT twiddles, init_tables() in mlkem.c)
  localparam logic [11:0] ZETA [128] = '{
    12'd1, 12'd1729, 12'd2580, 12'd3289, 12'd2642, 12'd630, 12'd1897, 12'd848,
    12'd1062, 12'd1919, 12'd193, 12'd797, 12'd2786, 12'd3260, 12'd569, 12'd1746,
    12'd296, 12'd2447, 12'd1339, 12'd1476, 12'd3046, 12'd56, 12'd2240, 12'd1333,
    12'd1426, 12'd2094, 12'd535, 12'd2882, 12'd2393, 12'd2879, 12'd1974, 12'd821,
    12'd289, 12'd331, 12'd3253, 12'd1756, 12'd1197, 12'd2304, 12'd2277, 12'd2055,
    12'd650, 12'd1977, 12'd2513, 12'd632, 12'd2865, 12'd33, 12'd1320, 12'd1915,
    12'd2319, 12'd1435, 12'd807, 12'd452, 12'd1438, 12'd2868, 12'd1534, 12'd2402,
    12'd2647, 12'd2617, 12'd1481, 12'd648, 12'd2474, 12'd3110, 12'd1227, 12'd910,
    12'd17, 12'd2761, 12'd583, 12'd2649, 12'd1637, 12'd723, 12'd2288, 12'd1100,
    12'd1409, 12'd2662, 12'd3281, 12'd233, 12'd756, 12'd2156, 12'd3015, 12'd3050,
    12'd1703, 12'd1651, 12'd2789, 12'd1789, 12'd1847, 12'd952, 12'd1461, 12'd2687,
    12'd939, 12'd2308, 12'd2437, 12'd2388, 12'd733, 12'd2337, 12'd268, 12'd641,
    12'd1584, 12'd2298, 12'd2037, 12'd3220, 12'd375, 12'd2549, 12'd2090, 12'd1645,
    12'd1063, 12'd319, 12'd2773, 12'd757, 12'd2099, 12'd561, 12'd2466, 12'd2594,
    12'd2804, 12'd1092, 12'd403, 12'd1026, 12'd1143, 12'd2150, 12'd2775, 12'd886,
    12'd1722, 12'd1212, 12'd1874, 12'd1029, 12'd2110, 12'd2935, 12'd885, 12'd2154
  };

  // Z2[i] = 17^(2*brv7(i)+1) mod q  (base-case multiply)
  localparam logic [11:0] ZETA2 [128] = '{
    12'd17, 12'd3312, 12'd2761, 12'd568, 12'd583, 12'd2746, 12'd2649, 12'd680,
    12'd1637, 12'd1692, 12'd723, 12'd2606, 12'd2288, 12'd1041, 12'd1100, 12'd2229,
    12'd1409, 12'd1920, 12'd2662, 12'd667, 12'd3281, 12'd48, 12'd233, 12'd3096,
    12'd756, 12'd2573, 12'd2156, 12'd1173, 12'd3015, 12'd314, 12'd3050, 12'd279,
    12'd1703, 12'd1626, 12'd1651, 12'd1678, 12'd2789, 12'd540, 12'd1789, 12'd1540,
    12'd1847, 12'd1482, 12'd952, 12'd2377, 12'd1461, 12'd1868, 12'd2687, 12'd642,
    12'd939, 12'd2390, 12'd2308, 12'd1021, 12'd2437, 12'd892, 12'd2388, 12'd941,
    12'd733, 12'd2596, 12'd2337, 12'd992, 12'd268, 12'd3061, 12'd641, 12'd2688,
    12'd1584, 12'd1745, 12'd2298, 12'd1031, 12'd2037, 12'd1292, 12'd3220, 12'd109,
    12'd375, 12'd2954, 12'd2549, 12'd780, 12'd2090, 12'd1239, 12'd1645, 12'd1684,
    12'd1063, 12'd2266, 12'd319, 12'd3010, 12'd2773, 12'd556, 12'd757, 12'd2572,
    12'd2099, 12'd1230, 12'd561, 12'd2768, 12'd2466, 12'd863, 12'd2594, 12'd735,
    12'd2804, 12'd525, 12'd1092, 12'd2237, 12'd403, 12'd2926, 12'd1026, 12'd2303,
    12'd1143, 12'd2186, 12'd2150, 12'd1179, 12'd2775, 12'd554, 12'd886, 12'd2443,
    12'd1722, 12'd1607, 12'd1212, 12'd2117, 12'd1874, 12'd1455, 12'd1029, 12'd2300,
    12'd2110, 12'd1219, 12'd2935, 12'd394, 12'd885, 12'd2444, 12'd2154, 12'd1175
  };

  localparam logic [2:0] OpNtt = 3'd0, OpIntt = 3'd1, OpBasemul = 3'd2, OpSub = 3'd4;

  // Z[1] * 3303 mod q: zeta of the last INTT layer with the 128^-1 scaling folded in.
  localparam logic [11:0] ZetaLastScaled = 12'((32'(ZETA[1]) * 32'd3303) % 32'(Q));

  localparam int unsigned WrLat   = 9;   // read to write: NTT, INTT, PADD, PSUB
  localparam int unsigned BmRdD   = 13;  // BASEMUL: read of dst
  localparam int unsigned BmWrLat = 17;  // BASEMUL: write of dst

  // =====================================================================
  // Step sequencing
  // =====================================================================
  logic run_q, ph_q;              // steps left to start; cycle parity
  logic [2:0] op_q;
  slot_t dst_q, sa_q, sb_q;
  logic acc_q;
  logic [2:0] m_q;                // NTT layer
  logic [5:0] w_q;                // step: butterflies use w_q[4:0], others all 6 bits

  logic is_bf, is_bm;
  assign is_bf = (op_q == OpNtt) || (op_q == OpIntt);
  assign is_bm = (op_q == OpBasemul);

  logic rd_fire, layer_end, step_last;
  assign rd_fire   = run_q && !ph_q;
  assign layer_end = &w_q[4:0];
  assign step_last = is_bf ? (layer_end && (op_q == OpNtt ? (m_q == 3'd6) : (m_q == 3'd0)))
                           : &w_q;

  // ---- butterfly addressing
  logic [6:0] half;               // words between the two halves of a block (64 >> m)
  logic [5:0] p0, p1;             // butterfly pair indices of this step
  logic [5:0] blk0, blk1;         // block of each pair
  logic [6:0] wa0, wb0, wa1, wb1; // word indices

  always_comb begin
    half = 7'd64 >> m_q;
    p0   = {w_q[4:0], 1'b0};
    p1   = {w_q[4:0], 1'b1};
    blk0 = p0 >> (3'd6 - m_q);
    blk1 = p1 >> (3'd6 - m_q);
    wa0  = (7'(blk0) << (3'd7 - m_q)) | (7'(p0) & (half - 7'd1));
    wa1  = (7'(blk1) << (3'd7 - m_q)) | (7'(p1) & (half - 7'd1));
    wb0  = wa0 + half;
    wb1  = wa1 + half;
  end

  function automatic logic [6:0] zeta_idx(logic [2:0] op, logic [2:0] m, logic [5:0] blk);
    return (op == OpNtt) ? 7'((8'd1 << m) + 8'(blk)) : 7'((8'd2 << m) - 8'd1 - 8'(blk));
  endfunction

  // Information that travels with a step: word address within the slot for each
  // bank port, and whether the two words of a pair are adjacent (m = 6).
  typedef struct packed {
    logic                 last;
    logic                 adj;
    logic [1:0][1:0][5:0] addr;   // [bank][port]
  } tag_t;
  tag_t tag_0;
  tag_t tag_q[1:BmWrLat];
  logic [BmWrLat:1] vld_q;

  always_comb begin
    tag_0      = '0;
    tag_0.last = step_last;
    tag_0.adj  = is_bf && (m_q == 3'd6);
    if (!is_bf) begin
      tag_0.addr = {4{w_q}};
    end else if (m_q != 3'd6) begin
      tag_0.addr[0][0] = wa0[6:1]; tag_0.addr[0][1] = wb0[6:1];
      tag_0.addr[1][0] = wa1[6:1]; tag_0.addr[1][1] = wb1[6:1];
    end else begin
      tag_0.addr[0][0] = wa0[6:1]; tag_0.addr[1][0] = wb0[6:1];
      tag_0.addr[0][1] = wa1[6:1]; tag_0.addr[1][1] = wb1[6:1];
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      run_q <= 1'b0;
      ph_q  <= 1'b0;
      op_q  <= '0;
      dst_q <= '0;
      sa_q  <= '0;
      sb_q  <= '0;
      acc_q <= 1'b0;
      m_q   <= '0;
      w_q   <= '0;
      vld_q <= '0;
    end else begin
      ph_q  <= !ph_q;
      vld_q <= {vld_q[BmWrLat-1:1], rd_fire};
      // Only BASEMUL uses the stages after the first write point.
      vld_q[WrLat+1] <= vld_q[WrLat] && is_bm;
      if (rd_fire) begin
        w_q <= w_q + 1'b1;
        if (is_bf && layer_end) begin
          w_q <= '0;
          m_q <= (op_q == OpNtt) ? m_q + 1'b1 : m_q - 1'b1;
        end
        if (step_last) run_q <= 1'b0;
      end
      if (start_i) begin
        run_q <= 1'b1;
        ph_q  <= 1'b0;
        w_q   <= '0;
        m_q   <= (op_i == OpNtt) ? 3'd0 : 3'd6;
        op_q  <= op_i;
        dst_q <= dst_i;
        sa_q  <= sa_i;
        sb_q  <= sb_i;
        acc_q <= acc_i;
      end
    end
  end

  // =====================================================================
  // Datapath. Index j = word pair (butterflies) or bank (other operations),
  // l = coefficient within the word. No resets: validity is tracked by vld_q.
  // =====================================================================
  logic [6:0] k_1[2];                  // zeta indices
  logic       scale_1, scale;          // last INTT layer
  coef_t      z_2[2];
  mem_data_t  x_2[2], y_2[2];          // the two words of each pair

  coef_t ma_3[2][2][2], mb_3[2][2][2]; // multiplier operands [j][l][lane]
  coef_t res  [2][2][2];               // multiplier results, 5 cycles later
  coef_t v_q  [2][2][3:8];             // value that bypasses the multipliers
  logic [8:2] scale_q;

  coef_t ra_9[2][2], rb_9[2][2];       // new coefficients of the x and y word
  coef_t m11_9[2], z2_9[2];            // operands of the second BASEMUL pass
  coef_t c00_q[2][9:15], c1_q[2][9:16];
  coef_t c0_16[2];
  mem_data_t d_15[2], d_16[2], bm_17[2];

  assign scale = (op_q == OpIntt) && (m_q == 3'd0);

  for (genvar j = 0; j < 2; j++) begin : gen_pair
    for (genvar l = 0; l < 2; l++) begin : gen_coef
      for (genvar n = 0; n < 2; n++) begin : gen_lane
        mlkem_cop_mulmod i_mulmod (
            .clk_i(clk_i), .a_i(ma_3[j][l][n]), .b_i(mb_3[j][l][n]), .res_o(res[j][l][n]));
      end
    end
  end

  always_ff @(posedge clk_i) begin
    tag_q[1] <= tag_0;
    for (int i = 2; i <= int'(BmWrLat); i++) tag_q[i] <= tag_q[i-1];

    // 0 -> 1 -> 2: zeta lookup next to the memory read
    k_1[0]  <= zeta_idx(op_q, m_q, blk0);
    k_1[1]  <= zeta_idx(op_q, m_q, blk1);
    scale_1 <= scale;
    scale_q <= {scale_q[7:2], scale_1};
    for (int j = 0; j < 2; j++) z_2[j] <= scale_1 ? ZetaLastScaled : ZETA[k_1[j]];

    // 1 -> 2: memory data, sorted into word pairs
    x_2[0] <= mem_rdata_i[0][0];
    y_2[0] <= tag_q[1].adj ? mem_rdata_i[1][0] : mem_rdata_i[0][1];
    x_2[1] <= tag_q[1].adj ? mem_rdata_i[0][1] : mem_rdata_i[1][0];
    y_2[1] <= mem_rdata_i[1][1];

    for (int j = 0; j < 2; j++) begin
      // 2 -> 3: sums and differences, multiplier operands
      for (int l = 0; l < 2; l++) begin
        automatic coef_t a = x_2[j][12*l+:12];
        automatic coef_t b = y_2[j][12*l+:12];
        automatic coef_t sum = add_q(a, b);
        automatic coef_t dif = (op_q == OpSub) ? sub_q(a, b) : sub_q(b, a);
        ma_3[j][l][0] <= z_2[j];
        mb_3[j][l][0] <= (op_q == OpNtt) ? b : dif;
        ma_3[j][l][1] <= 12'd3303;
        mb_3[j][l][1] <= sum;
        v_q[j][l][3]  <= (op_q == OpNtt) ? a : (op_q == OpSub) ? dif : sum;
        for (int i = 4; i <= 8; i++) v_q[j][l][i] <= v_q[j][l][i-1];
      end
      if (is_bm) begin
        ma_3[j][0][0] <= x_2[j][11:0];  mb_3[j][0][0] <= y_2[j][11:0];   // a0*b0
        ma_3[j][0][1] <= x_2[j][23:12]; mb_3[j][0][1] <= y_2[j][23:12];  // a1*b1
        ma_3[j][1][0] <= x_2[j][11:0];  mb_3[j][1][0] <= y_2[j][23:12];  // a0*b1
        ma_3[j][1][1] <= x_2[j][23:12]; mb_3[j][1][1] <= y_2[j][11:0];   // a1*b0
        if (vld_q[9]) begin
          ma_3[j][0][0] <= m11_9[j];    mb_3[j][0][0] <= z2_9[j];        // second pass
        end
      end

      // 8 -> 9: end of the butterfly, PADD, PSUB
      for (int l = 0; l < 2; l++) begin
        ra_9[j][l] <= (op_q == OpNtt) ? add_q(v_q[j][l][8], res[j][l][0])
                                      : (scale_q[8] ? res[j][l][1] : v_q[j][l][8]);
        rb_9[j][l] <= (op_q == OpNtt) ? sub_q(v_q[j][l][8], res[j][l][0]) : res[j][l][0];
      end

      // BASEMUL: c0 = a0*b0 + (a1*b1)*Z2[word], c1 = a0*b1 + a1*b0, result (dst if acc) + c
      m11_9[j]    <= res[j][0][1];
      z2_9[j]     <= ZETA2[{tag_q[8].addr[0][0], 1'(j)}];
      c00_q[j][9] <= res[j][0][0];
      c1_q[j][9]  <= add_q(res[j][1][0], res[j][1][1]);
      for (int i = 10; i <= 15; i++) c00_q[j][i] <= c00_q[j][i-1];
      for (int i = 10; i <= 16; i++) c1_q[j][i] <= c1_q[j][i-1];
      c0_16[j] <= add_q(c00_q[j][15], res[j][0][0]);
      d_15[j]  <= mem_rdata_i[j][0];
      d_16[j]  <= d_15[j];
      bm_17[j] <= acc_q ? {add_q(d_16[j][23:12], c1_q[j][16]), add_q(d_16[j][11:0], c0_16[j])}
                        : {c1_q[j][16], c0_16[j]};
    end
  end

  // =====================================================================
  // Memory ports
  // =====================================================================
  logic wr_bf, wr_as, wr_bm, rd_d;
  mem_data_t nx[2], ny[2];             // new words of each pair
  assign wr_bf = vld_q[WrLat] && is_bf;
  assign wr_as = vld_q[WrLat] && !is_bf && !is_bm;
  assign rd_d  = vld_q[BmRdD];
  assign wr_bm = vld_q[BmWrLat];
  assign done_o = ((wr_bf || wr_as) && tag_q[WrLat].last) || (wr_bm && tag_q[BmWrLat].last);

  always_comb begin
    for (int j = 0; j < 2; j++) begin
      nx[j] = {ra_9[j][1], ra_9[j][0]};
      ny[j] = {rb_9[j][1], rb_9[j][0]};
    end
    for (int k = 0; k < 2; k++) begin
      // Port a: reads in even cycles; odd cycles write, or read dst for BASEMUL.
      mem_en_o[k][0]   = rd_fire || wr_bf || wr_as || rd_d;
      mem_we_o[k][0]   = wr_bf || wr_as;
      mem_addr_o[k][0] = !ph_q ? {is_bf ? dst_q : sa_q, tag_0.addr[k][0]}
                               : {dst_q, is_bm ? tag_q[BmRdD].addr[k][0] : tag_q[WrLat].addr[k][0]};
      // Port b: reads in even cycles; odd cycles write.
      mem_en_o[k][1]   = rd_fire || wr_bf || wr_bm;
      mem_we_o[k][1]   = wr_bf || wr_bm;
      mem_addr_o[k][1] = !ph_q ? {is_bf ? dst_q : sb_q, tag_0.addr[k][1]}
                               : {dst_q, is_bm ? tag_q[BmWrLat].addr[k][1] : tag_q[WrLat].addr[k][1]};
    end
    mem_wdata_o[0][0] = nx[0];
    mem_wdata_o[0][1] = is_bm ? bm_17[0] : (tag_q[WrLat].adj ? nx[1] : ny[0]);
    mem_wdata_o[1][0] = tag_q[WrLat].adj ? ny[0] : nx[1];
    mem_wdata_o[1][1] = is_bm ? bm_17[1] : ny[1];
  end

endmodule
