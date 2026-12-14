// Polynomial unit of the ML-KEM co-processor: a vector unit of eight
// butterfly lanes for NTT, INTT, BASEMUL, PADD and PSUB.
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
// Lanes. Each of the eight lanes has one pipelined modular multiplier
// (mlkem_cop_mulmod) plus adders, and computes one butterfly per cycle:
//   NTT  (Cooley-Tukey):   a' = a + z*b,  b' = a - z*b
//   INTT (Gentleman-Sande): a' = a + b,    b' = z*(b - a)
// A step reads two rows X and Y (16 coefficients) through a gather network
// that forms the eight (a, b) pairs, and writes them back through the inverse
// network. Memory row r holds coefficients 8r..8r+7.
//
// NTT/INTT layers. Layer m (m = 0..6) has len = 128 >> m and 16 steps.
//   len >= 8 (m <= 4): X and Y = X + len/8 are different rows; lane i takes
//                      a = X[i], b = Y[i]; all lanes share one zeta.
//   len  = 4 (m = 5):  X = 2s, Y = 2s+1; each row is one block, lanes 0-3 take
//                      the pairs (q, q+4) of X, lanes 4-7 those of Y.
//   len  = 2 (m = 6):  as m = 5 with pairs (0,2), (1,3), (4,6), (5,7).
// X and Y always differ in exactly one bit of the row index, so they lie in
// different memory banks: a step reads port a of both banks and writes port b
// of both banks, one step per cycle. A step whose rows still have a write
// pending waits (row scoreboard); this costs a few cycles between some layers.
// INTT folds the multiplication by 3303 into its last layer (m = 0):
// a' = 3303*(a + b), b' = (Z[1]*3303)*(b - a). That layer needs two products
// per butterfly, so each of its steps takes two cycles (h = 0: b', h = 1: a').
//
// BASEMUL. One row (four coefficient pairs) per two cycles, Karatsuba style:
//   h = 0: lanes 0-3 a0*b0, lanes 4-7 a1*b1
//   h = 1: lanes 0-3 (a0+a1)*(b0+b1); lanes 4-7 (a1*b1)*Z2 of an earlier row
//   c0 = a0*b0 + (a1*b1)*Z2,  c1 = (a0+a1)*(b0+b1) - a0*b0 - a1*b1  (mod q)
// sa row and sb row (same row index, so the same bank) are read on both ports
// in h = 0 cycles; dst is read for acc and written in h = 1 cycles.
//
// PADD/PSUB. One row per two cycles (sa and sb share a bank), no multiplier.
//
// In the signal names a number n means "valid n cycles after the read of the
// step": read to write is 9 cycles (17 for BASEMUL, which passes the
// multipliers twice).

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

  localparam logic [2:0] OpNtt = 3'd0, OpIntt = 3'd1, OpBasemul = 3'd2,
                         OpAdd = 3'd3, OpSub = 3'd4;

  // Z[1] * 3303 mod q: zeta of the last INTT layer with the 128^-1 scaling folded in.
  localparam logic [11:0] ZetaLastScaled = 12'((32'(ZETA[1]) * 32'd3303) % 32'(Q));

  localparam int unsigned WrLat   = 9;   // read to write: NTT, INTT, PADD, PSUB
  localparam int unsigned BmRdD   = 13;  // BASEMUL: read of dst
  localparam int unsigned BmWrLat = 17;  // BASEMUL: write of dst

  // ---- lane mapping helpers
  // Row X of step s in layer m (the bit of weight len/8 is 0; Y = X with it set).
  function automatic row_t row_x(logic [2:0] m, logic [3:0] s);
    unique case (m)
      3'd0:    return {1'b0, s};
      3'd1:    return {s[3], 1'b0, s[2:0]};
      3'd2:    return {s[3:2], 1'b0, s[1:0]};
      3'd3:    return {s[3:1], 1'b0, s[0]};
      default: return {s, 1'b0};
    endcase
  endfunction

  function automatic row_t row_y(logic [2:0] m, logic [3:0] s);
    unique case (m)
      3'd0:    return {1'b1, s};
      3'd1:    return {s[3], 1'b1, s[2:0]};
      3'd2:    return {s[3:2], 1'b1, s[1:0]};
      3'd3:    return {s[3:1], 1'b1, s[0]};
      default: return {s, 1'b1};
    endcase
  endfunction

  // Lane i of layer m: whether its pair is in row Y, and the positions of a and b.
  function automatic logic lane_in_y(logic [2:0] m, int unsigned i);
    return (m >= 3'd5) && (i >= 4);
  endfunction

  function automatic logic [2:0] lane_apos(logic [2:0] m, int unsigned i);
    logic [2:0] q;
    q = 3'(i & 3);
    if (m <= 3'd4) return 3'(i);
    if (m == 3'd5) return q;
    return {q[1], 1'b0, q[0]};
  endfunction

  function automatic logic [2:0] lane_bpos(logic [2:0] m, int unsigned i);
    if (m <= 3'd4) return 3'(i);
    if (m == 3'd5) return lane_apos(m, i) + 3'd4;
    return lane_apos(m, i) + 3'd2;
  endfunction

  function automatic coef_t lane_coef(mem_data_t row, logic [2:0] pos);
    return row[12*pos+:12];
  endfunction

  // =====================================================================
  // Step sequencing
  // =====================================================================
  logic run_q;
  logic [2:0] op_q;
  slot_t dst_q, sa_q, sb_q;
  logic acc_q;
  logic [2:0] m_q;                // NTT layer
  logic [4:0] s_q;                // step: NTT/INTT use s_q[3:0], others the row
  logic h_q;                      // second cycle of a two-cycle step
  logic [RowsSlot-1:0] busy_q;    // rows with a pending write (NTT/INTT)

  logic is_bf, is_bm, is_as, half, two;
  assign is_bf = (op_q == OpNtt) || (op_q == OpIntt);
  assign is_bm = (op_q == OpBasemul);
  assign is_as = !is_bf && !is_bm;
  assign half  = (op_q == OpIntt) && (m_q == 3'd0);
  assign two   = !is_bf || half;

  row_t rx, ry;
  assign rx = is_bf ? row_x(m_q, s_q[3:0]) : s_q;
  assign ry = is_bf ? row_y(m_q, s_q[3:0]) : s_q;

  logic stall, fire, rd0, step_end, layer_end, step_last;
  assign stall     = is_bf && !h_q && (busy_q[rx] || busy_q[ry]);
  assign fire      = run_q && !stall;
  assign rd0       = fire && !h_q;
  assign step_end  = !two || h_q;
  assign layer_end = is_bf ? &s_q[3:0] : &s_q;
  assign step_last = layer_end && (!is_bf || (op_q == OpNtt ? (m_q == 3'd6) : (m_q == 3'd0)));

  // Information that travels with a step.
  typedef struct packed {
    logic       vld;
    logic       bm;     // BASEMUL step: only these continue after the write at 9
    logic       h;
    logic       rd;     // rows were read for it
    logic       last;   // the write of this entry finishes the operation
    logic [2:0] m;
    row_t       x;
    row_t       y;
  } tag_t;
  tag_t tag_0;
  tag_t tag_q[1:BmWrLat];

  always_comb begin
    tag_0      = '0;
    // PADD/PSUB have nothing to do in their second cycle.
    tag_0.vld  = fire && !(is_as && h_q);
    tag_0.bm   = is_bm;
    tag_0.h    = h_q;
    tag_0.rd   = rd0;
    // The write of a two-cycle butterfly step happens with h = 1, that of
    // BASEMUL/PADD/PSUB with h = 0.
    tag_0.last = step_last && (is_bf ? step_end : !h_q);
    tag_0.m    = m_q;
    tag_0.x    = rx;
    tag_0.y    = ry;
  end

  // Writes of the butterfly steps and the other operations (see the datapath).
  logic half_9, wr_bf, hold_b, wr_as, rd_d, wr_bm;
  assign half_9 = (op_q == OpIntt) && (tag_q[WrLat].m == 3'd0);
  assign wr_bf  = tag_q[WrLat].vld && is_bf && (!half_9 || tag_q[WrLat].h);
  assign hold_b = tag_q[WrLat].vld && is_bf && half_9 && !tag_q[WrLat].h;
  assign wr_as  = tag_q[WrLat].vld && is_as;
  assign rd_d   = tag_q[BmRdD].vld && is_bm && !tag_q[BmRdD].h && acc_q;
  assign wr_bm  = tag_q[BmWrLat].vld && is_bm && !tag_q[BmWrLat].h;
  assign done_o = ((wr_bf || wr_as) && tag_q[WrLat].last) || (wr_bm && tag_q[BmWrLat].last);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      run_q  <= 1'b0;
      op_q   <= '0;
      dst_q  <= '0;
      sa_q   <= '0;
      sb_q   <= '0;
      acc_q  <= 1'b0;
      m_q    <= '0;
      s_q    <= '0;
      h_q    <= 1'b0;
      busy_q <= '0;
      for (int i = 1; i <= int'(BmWrLat); i++) tag_q[i] <= '0;
    end else begin
      tag_q[1] <= tag_0;
      for (int i = 2; i <= int'(BmWrLat); i++) tag_q[i] <= tag_q[i-1];
      // Only BASEMUL uses the stages after the first write point, so a following
      // BASEMUL never sees entries of the operation before it there.
      tag_q[WrLat+1].vld <= tag_q[WrLat].vld && tag_q[WrLat].bm;
      // Scoreboard: rows become busy when read and free when written back.
      if (wr_bf) begin
        busy_q[tag_q[WrLat].x] <= 1'b0;
        busy_q[tag_q[WrLat].y] <= 1'b0;
      end
      if (rd0 && is_bf) begin
        busy_q[rx] <= 1'b1;
        busy_q[ry] <= 1'b1;
      end
      if (fire) begin
        h_q <= two && !h_q;
        if (step_end) begin
          s_q <= s_q + 1'b1;
          if (is_bf && layer_end) begin
            s_q <= '0;
            m_q <= (op_q == OpNtt) ? m_q + 1'b1 : m_q - 1'b1;
          end
          if (step_last) run_q <= 1'b0;
        end
      end
      if (start_i) begin
        run_q  <= 1'b1;
        s_q    <= '0;
        h_q    <= 1'b0;
        busy_q <= '0;
        m_q    <= (op_i == OpNtt) ? 3'd0 : 3'd6;
        op_q   <= op_i;
        dst_q  <= dst_i;
        sa_q   <= sa_i;
        sb_q   <= sb_i;
        acc_q  <= acc_i;
      end
    end
  end

  // =====================================================================
  // Datapath. Index i = lane, k = coefficient pair of a row (BASEMUL).
  // No resets: validity is tracked by the tags.
  // =====================================================================
  logic [6:0] k_1[Lanes];               // zeta index of each lane
  logic       scale_1;
  coef_t      z_2[Lanes];
  mem_data_t  x_2, y_2;                 // rows X and Y (sa and sb row)

  coef_t ma_3[Lanes], mb_3[Lanes];      // multiplier operands
  coef_t res [Lanes];                   // multiplier results, 5 cycles later
  coef_t v_q [Lanes][3:8];              // value that bypasses the multiplier
  coef_t a_9[Lanes], b_9[Lanes];        // new a and b of each lane
  coef_t bh_q[Lanes];                   // b' of the first cycle of a last-layer INTT step

  // BASEMUL
  coef_t s_9[4], m11_9[4], z2_9[4];     // a0b0 + a1b1, a1b1 and its zeta
  coef_t c00_q[4][9:15], c1_q[4][10:16];
  coef_t c0_16[4];
  mem_data_t d_15, d_16, bm_17;

  for (genvar i = 0; i < Lanes; i++) begin : gen_lane
    mlkem_cop_mulmod i_mulmod (.clk_i(clk_i), .a_i(ma_3[i]), .b_i(mb_3[i]), .res_o(res[i]));
  end

  // Zeta index of lane i at issue: block of its a coefficient in layer m.
  logic [6:0] k_0[Lanes];
  always_comb begin
    for (int i = 0; i < Lanes; i++) begin
      automatic row_t       r  = lane_in_y(m_q, i) ? ry : rx;
      automatic logic [7:0] ca = {r, lane_apos(m_q, i)};
      automatic logic [6:0] blk = 7'(ca >> (4'd8 - 4'(m_q)));
      k_0[i] = (op_q == OpNtt) ? 7'((8'd1 << m_q) + 8'(blk)) : 7'((8'd2 << m_q) - 8'd1 - 8'(blk));
    end
  end

  always_ff @(posedge clk_i) begin
    // 0 -> 1 -> 2: zeta lookup next to the memory read
    k_1     <= k_0;
    scale_1 <= half;
    for (int i = 0; i < Lanes; i++) z_2[i] <= scale_1 ? ZetaLastScaled : ZETA[k_1[i]];

    // 1 -> 2: memory rows. A step reads X and Y on port a of both banks;
    // BASEMUL/PADD/PSUB read sa and sb on both ports of one bank.
    if (tag_q[1].rd) begin
      x_2 <= mem_rdata_i[row_bank(tag_q[1].x)][0];
      y_2 <= is_bf ? mem_rdata_i[!row_bank(tag_q[1].x)][0] : mem_rdata_i[row_bank(tag_q[1].x)][1];
    end

    // 2 -> 3: gather network, sums and differences, multiplier operands
    for (int i = 0; i < Lanes; i++) begin
      automatic logic [2:0] m  = tag_q[2].m;
      automatic mem_data_t  ra = lane_in_y(m, i) ? y_2 : x_2;
      automatic mem_data_t  rb = (m <= 3'd4) ? y_2 : ra;
      automatic coef_t a = is_bf ? lane_coef(ra, lane_apos(m, i)) : lane_coef(x_2, 3'(i));
      automatic coef_t b = is_bf ? lane_coef(rb, lane_bpos(m, i)) : lane_coef(y_2, 3'(i));
      automatic coef_t sum = add_q(a, b);
      automatic coef_t dif = (op_q == OpSub) ? sub_q(a, b) : sub_q(b, a);
      ma_3[i]   <= z_2[i];
      mb_3[i]   <= (op_q == OpNtt) ? b : dif;
      v_q[i][3] <= (op_q == OpNtt) ? a : (op_q == OpSub) ? dif : sum;
      if (op_q == OpIntt && m == 3'd0 && tag_q[2].h) begin
        ma_3[i] <= 12'd3303;
        mb_3[i] <= sum;
      end
      for (int n = 4; n <= 8; n++) v_q[i][n] <= v_q[i][n-1];
    end
    if (is_bm) begin
      for (int k = 0; k < 4; k++) begin
        automatic coef_t a0 = lane_coef(x_2, 3'(2*k)), a1 = lane_coef(x_2, 3'(2*k+1));
        automatic coef_t b0 = lane_coef(y_2, 3'(2*k)), b1 = lane_coef(y_2, 3'(2*k+1));
        if (!tag_q[2].h) begin
          ma_3[k] <= a0;  mb_3[k] <= b0;                      // a0*b0
          ma_3[k+4] <= a1;  mb_3[k+4] <= b1;                  // a1*b1
        end else begin
          ma_3[k] <= add_q(a0, a1);  mb_3[k] <= add_q(b0, b1);  // (a0+a1)*(b0+b1)
        end
        if (tag_q[9].vld && !tag_q[9].h) begin
          ma_3[k+4] <= z2_9[k];  mb_3[k+4] <= m11_9[k];       // second pass: (a1*b1)*Z2
        end
      end
    end

    // 8 -> 9: end of the butterfly, PADD, PSUB
    for (int i = 0; i < Lanes; i++) begin
      a_9[i] <= (op_q == OpNtt) ? add_q(v_q[i][8], res[i])
                                : ((op_q == OpIntt && tag_q[8].m == 3'd0) ? res[i] : v_q[i][8]);
      b_9[i] <= (op_q == OpNtt) ? sub_q(v_q[i][8], res[i]) : res[i];
      if (hold_b) bh_q[i] <= b_9[i];
    end

    // BASEMUL tail
    for (int k = 0; k < 4; k++) begin
      s_9[k]      <= add_q(res[k], res[k+4]);
      m11_9[k]    <= res[k+4];
      z2_9[k]     <= ZETA2[{tag_q[8].x, 2'(k)}];
      c00_q[k][9] <= res[k];
      for (int n = 10; n <= 15; n++) c00_q[k][n] <= c00_q[k][n-1];
      c1_q[k][10] <= sub_q(res[k], s_9[k]);   // the product (a0+a1)*(b0+b1) arrives at 9
      for (int n = 11; n <= 16; n++) c1_q[k][n] <= c1_q[k][n-1];
      c0_16[k]    <= add_q(c00_q[k][15], res[k+4]);
    end
    d_15 <= mem_rdata_i[row_bank(tag_q[14].x)][0];
    d_16 <= d_15;
    for (int k = 0; k < 4; k++) begin
      bm_17[24*k+:12]    <= acc_q ? add_q(lane_coef(d_16, 3'(2*k)), c0_16[k]) : c0_16[k];
      bm_17[24*k+12+:12] <= acc_q ? add_q(lane_coef(d_16, 3'(2*k+1)), c1_q[k][16]) : c1_q[k][16];
    end
  end

  // =====================================================================
  // Scatter network and memory ports
  // =====================================================================
  mem_data_t nx, ny, nd;   // new rows X and Y; PADD/PSUB result row
  always_comb begin
    automatic logic [2:0] m = tag_q[WrLat].m;
    nx = '0;
    ny = '0;
    for (int i = 0; i < Lanes; i++) begin
      automatic coef_t bn = half_9 ? bh_q[i] : b_9[i];
      if (lane_in_y(m, i)) begin
        ny[12*lane_apos(m, i)+:12] = a_9[i];
        ny[12*lane_bpos(m, i)+:12] = bn;
      end else if (m <= 3'd4) begin
        nx[12*i+:12] = a_9[i];
        ny[12*i+:12] = bn;
      end else begin
        nx[12*lane_apos(m, i)+:12] = a_9[i];
        nx[12*lane_bpos(m, i)+:12] = bn;
      end
      nd[12*i+:12] = a_9[i];
    end
  end

  always_comb begin
    for (int k = 0; k < 2; k++) begin
      // Port a: reads of a step; dst read of BASEMUL with acc.
      mem_en_o[k][0]    = 1'b0;
      mem_we_o[k][0]    = 1'b0;
      mem_addr_o[k][0]  = '0;
      mem_wdata_o[k][0] = '0;
      if (rd0 && (is_bf || row_bank(rx) == 1'(k))) begin
        mem_en_o[k][0]   = 1'b1;
        mem_addr_o[k][0] = is_bf ? {dst_q, bank_row((row_bank(rx) == 1'(k)) ? rx : ry)}
                                 : {sa_q, bank_row(rx)};
      end
      if (rd_d && row_bank(tag_q[BmRdD].x) == 1'(k)) begin
        mem_en_o[k][0]   = 1'b1;
        mem_addr_o[k][0] = {dst_q, bank_row(tag_q[BmRdD].x)};
      end
      // Port b: sb read of BASEMUL/PADD/PSUB; every write.
      mem_en_o[k][1]    = 1'b0;
      mem_we_o[k][1]    = 1'b0;
      mem_addr_o[k][1]  = '0;
      mem_wdata_o[k][1] = '0;
      if (rd0 && !is_bf && row_bank(rx) == 1'(k)) begin
        mem_en_o[k][1]   = 1'b1;
        mem_addr_o[k][1] = {sb_q, bank_row(rx)};
      end
      if (wr_bf) begin
        mem_en_o[k][1]    = 1'b1;
        mem_we_o[k][1]    = 1'b1;
        mem_addr_o[k][1]  = {dst_q, bank_row((row_bank(tag_q[WrLat].x) == 1'(k)) ? tag_q[WrLat].x
                                                                                : tag_q[WrLat].y)};
        mem_wdata_o[k][1] = (row_bank(tag_q[WrLat].x) == 1'(k)) ? nx : ny;
      end
      if (wr_as && row_bank(tag_q[WrLat].x) == 1'(k)) begin
        mem_en_o[k][1]    = 1'b1;
        mem_we_o[k][1]    = 1'b1;
        mem_addr_o[k][1]  = {dst_q, bank_row(tag_q[WrLat].x)};
        mem_wdata_o[k][1] = nd;
      end
      if (wr_bm && row_bank(tag_q[BmWrLat].x) == 1'(k)) begin
        mem_en_o[k][1]    = 1'b1;
        mem_we_o[k][1]    = 1'b1;
        mem_addr_o[k][1]  = {dst_q, bank_row(tag_q[BmWrLat].x)};
        mem_wdata_o[k][1] = bm_17;
      end
    end
  end

endmodule
