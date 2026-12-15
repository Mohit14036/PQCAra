`include "pqc_config.vh"
`timescale 1ns/1ps
// polyvec_basemul_acc.v -- matches ref/polyvec.c's
// polyvec_basemul_acc_montgomery() EXACTLY for K=3 (Kyber-768, the
// default build used throughout this project):
//
//   poly_basemul_montgomery(r, &a[0], &b[0]);
//   for(i=1;i<KYBER_K;i++) {
//     poly_basemul_montgomery(&t, &a[i], &b[i]);
//     poly_add(r, r, &t);
//   }
//   poly_reduce(r);   // barrett_reduce every coefficient
//
// where poly_basemul_montgomery loops i=0..63 calling ref/ntt.c's
// basemul() twice per i (chunks [4i,4i+1] and [4i+2,4i+3], zetas
// zetas[64+i] and -zetas[64+i]):
//   basemul(r,a,b,zeta): r0=fqmul(a1,b1); r0=fqmul(r0,zeta); r0+=fqmul(a0,b0);
//                        r1=fqmul(a0,b1); r1+=fqmul(a1,b0);
//
// Two implementations, selected by the PQC_BM_G build option
// (pqc_config.vh):
//
//   polyvec_basemul_acc_serial (PQC_BM_G = 0): one 4-coefficient basemul
//     group of one polynomial pair per cycle (10 montgomery_reduce
//     instances), looped over the K=3 pairs, then a separate 256-cycle
//     barrett_reduce pass. 3*64 + 256 cycles.
//
//   polyvec_basemul_acc_par (PQC_BM_G = G >= 1): G groups per cycle, each
//     evaluating all K=3 pairs together and reducing the sum immediately.
//     64/G cycles; 30*G multipliers and 4*G Barrett reducers. The
//     reference accumulates r = bm0; r += bm1; r += bm2 in int16 and then
//     Barrett-reduces; int16 addition wraps identically whether the three
//     terms are added in sequence or in one expression, so fusing the
//     reduction into the same cycle is bit-exact.

module polyvec_basemul_acc_serial (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start_i,
    input  wire [4095:0] a0_in, a1_in, a2_in,   // K=3 polys of vector a
    input  wire [4095:0] b0_in, b1_in, b2_in,   // K=3 polys of vector b
    output reg  [4095:0] r_out,
    output reg            done
);

  reg signed [15:0] zetas [0:127];
  initial begin
    zetas[0]=-1044;  zetas[1]=-758;   zetas[2]=-359;   zetas[3]=-1517;
    zetas[4]=1493;   zetas[5]=1422;   zetas[6]=287;    zetas[7]=202;
    zetas[8]=-171;   zetas[9]=622;    zetas[10]=1577;  zetas[11]=182;
    zetas[12]=962;   zetas[13]=-1202; zetas[14]=-1474; zetas[15]=1468;
    zetas[16]=573;   zetas[17]=-1325; zetas[18]=264;   zetas[19]=383;
    zetas[20]=-829;  zetas[21]=1458;  zetas[22]=-1602; zetas[23]=-130;
    zetas[24]=-681;  zetas[25]=1017;  zetas[26]=732;   zetas[27]=608;
    zetas[28]=-1542; zetas[29]=411;   zetas[30]=-205;  zetas[31]=-1571;
    zetas[32]=1223;  zetas[33]=652;   zetas[34]=-552;  zetas[35]=1015;
    zetas[36]=-1293; zetas[37]=1491;  zetas[38]=-282;  zetas[39]=-1544;
    zetas[40]=516;   zetas[41]=-8;    zetas[42]=-320;  zetas[43]=-666;
    zetas[44]=-1618; zetas[45]=-1162; zetas[46]=126;   zetas[47]=1469;
    zetas[48]=-853;  zetas[49]=-90;   zetas[50]=-271;  zetas[51]=830;
    zetas[52]=107;   zetas[53]=-1421; zetas[54]=-247;  zetas[55]=-951;
    zetas[56]=-398;  zetas[57]=961;   zetas[58]=-1508; zetas[59]=-725;
    zetas[60]=448;   zetas[61]=-1065; zetas[62]=677;   zetas[63]=-1275;
    zetas[64]=-1103; zetas[65]=430;   zetas[66]=555;   zetas[67]=843;
    zetas[68]=-1251; zetas[69]=871;   zetas[70]=1550;  zetas[71]=105;
    zetas[72]=422;   zetas[73]=587;   zetas[74]=177;   zetas[75]=-235;
    zetas[76]=-291;  zetas[77]=-460;  zetas[78]=1574;  zetas[79]=1653;
    zetas[80]=-246;  zetas[81]=778;   zetas[82]=1159;  zetas[83]=-147;
    zetas[84]=-777;  zetas[85]=1483;  zetas[86]=-602;  zetas[87]=1119;
    zetas[88]=-1590; zetas[89]=644;   zetas[90]=-872;  zetas[91]=349;
    zetas[92]=418;   zetas[93]=329;   zetas[94]=-156;  zetas[95]=-75;
    zetas[96]=817;   zetas[97]=1097;  zetas[98]=603;   zetas[99]=610;
    zetas[100]=1322; zetas[101]=-1285;zetas[102]=-1465;zetas[103]=384;
    zetas[104]=-1215;zetas[105]=-136; zetas[106]=1218; zetas[107]=-1335;
    zetas[108]=-874; zetas[109]=220;  zetas[110]=-1187;zetas[111]=-1659;
    zetas[112]=-1185;zetas[113]=-1530;zetas[114]=-1278;zetas[115]=794;
    zetas[116]=-1510;zetas[117]=-854; zetas[118]=-870; zetas[119]=478;
    zetas[120]=-108; zetas[121]=-308; zetas[122]=996;  zetas[123]=991;
    zetas[124]=958;  zetas[125]=-1460;zetas[126]=1522; zetas[127]=1628;
  end

  reg signed [15:0] a_mem [0:255];
  reg signed [15:0] b_mem [0:255];
  reg signed [15:0] r_mem [0:255];

  reg [1:0] poly_idx;   // 0,1,2 -- which of a[k]/b[k] we're on
  reg [6:0] i_r;        // 0..63 (KYBER_N/4)
  reg [8:0] barrett_j;
  reg [3:0] drain_r;    // cycles left while the pipeline empties

  typedef enum logic [2:0] {IDLE, LOAD_POLY, RUN, FLUSH, BARRETT, BFLUSH, DONE} state_e;
  state_e state_q, state_d;
  integer li;

  // ---- pipelined group datapath -------------------------------------
  // Operands of group i_r are registered (1 cycle) and then go through
  // basemul_group_p (7 cycles); the result of an issued group is written
  // back 8 cycles later, using the delayed index / accumulate flag below.
  localparam integer BM_LAT = 8;
  reg signed [15:0] ra0, ra1, ra2, ra3, rb0, rb1, rb2, rb3, rzeta;
  always @(posedge clk) begin
    ra0 <= a_mem[4*i_r+0];  ra1 <= a_mem[4*i_r+1];
    ra2 <= a_mem[4*i_r+2];  ra3 <= a_mem[4*i_r+3];
    rb0 <= b_mem[4*i_r+0];  rb1 <= b_mem[4*i_r+1];
    rb2 <= b_mem[4*i_r+2];  rb3 <= b_mem[4*i_r+3];
    rzeta <= zetas[64+i_r];
  end
  wire signed [15:0] r0_new, r1_new, r2_new, r3_new;
  basemul_group_p u_grp (.clk(clk),
      .a0(ra0), .a1(ra1), .a2(ra2), .a3(ra3),
      .b0(rb0), .b1(rb1), .b2(rb2), .b3(rb3), .zeta(rzeta),
      .r0(r0_new), .r1(r1_new), .r2(r2_new), .r3(r3_new));

  wire issue_bm = (state_q == RUN);
  reg [BM_LAT-1:0] bm_v;                 // stage valid bits
  reg [BM_LAT-1:0] bm_acc;               // accumulate flag per stage
  reg [6:0]        bm_idx [0:BM_LAT-1];  // group index per stage
  integer ci;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) bm_v <= {BM_LAT{1'b0}};
    else        bm_v <= {bm_v[BM_LAT-2:0], issue_bm};
  end
  always @(posedge clk) begin
    bm_acc <= {bm_acc[BM_LAT-2:0], (poly_idx != 2'd0)};
    bm_idx[0] <= i_r;
    for (ci = 1; ci < BM_LAT; ci = ci + 1) bm_idx[ci] <= bm_idx[ci-1];
  end
  wire [6:0] w_idx = bm_idx[BM_LAT-1];
  wire       w_acc = bm_acc[BM_LAT-1];

  // ---- pipelined Barrett pass over the accumulated result -------------
  reg signed [15:0] bar_x;
  wire signed [15:0] barrett_out;
  always @(posedge clk) bar_x <= r_mem[barrett_j];
  barrett_pipe i_barrett (.clk(clk), .a(bar_x), .r(barrett_out));
  reg [3:0]  bar_v;
  reg [8:0]  bar_idx [0:3];
  integer bi2;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) bar_v <= 4'd0;
    else        bar_v <= {bar_v[2:0], (state_q == BARRETT)};
  end
  always @(posedge clk) begin
    bar_idx[0] <= barrett_j;
    for (bi2 = 1; bi2 < 4; bi2 = bi2 + 1) bar_idx[bi2] <= bar_idx[bi2-1];
  end


  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q <= IDLE;
      done    <= 1'b0;
      poly_idx <= 2'd0;
      barrett_j <= 9'd0;
      drain_r <= 4'd0;
    end else begin
      state_q <= state_d;

      // write-back of the group that just left the pipeline
      if (bm_v[BM_LAT-1]) begin
        if (!w_acc) begin
          r_mem[4*w_idx+0] <= r0_new;
          r_mem[4*w_idx+1] <= r1_new;
          r_mem[4*w_idx+2] <= r2_new;
          r_mem[4*w_idx+3] <= r3_new;
        end else begin
          r_mem[4*w_idx+0] <= r_mem[4*w_idx+0] + r0_new;
          r_mem[4*w_idx+1] <= r_mem[4*w_idx+1] + r1_new;
          r_mem[4*w_idx+2] <= r_mem[4*w_idx+2] + r2_new;
          r_mem[4*w_idx+3] <= r_mem[4*w_idx+3] + r3_new;
        end
      end
      // write-back of the Barrett-reduced coefficient
      if (bar_v[3]) r_mem[bar_idx[3]] <= barrett_out;

      case (state_q)
        IDLE: begin
          done <= 1'b0;
          if (start_i) begin
            poly_idx <= 2'd0;
            i_r      <= 7'd0;
          end
        end
        LOAD_POLY: begin
          case (poly_idx)
            2'd0: for (li=0; li<256; li=li+1) begin a_mem[li] = a0_in[16*li +: 16]; b_mem[li] = b0_in[16*li +: 16]; end
            2'd1: for (li=0; li<256; li=li+1) begin a_mem[li] = a1_in[16*li +: 16]; b_mem[li] = b1_in[16*li +: 16]; end
            2'd2: for (li=0; li<256; li=li+1) begin a_mem[li] = a2_in[16*li +: 16]; b_mem[li] = b2_in[16*li +: 16]; end
          endcase
          i_r <= 7'd0;
        end
        RUN: begin
          if (i_r == 7'd63) begin
            poly_idx <= poly_idx + 1;
            if (poly_idx == 2'd2) begin
              barrett_j <= 9'd0;      // Barrett pass starts after the pipeline drains
              drain_r   <= BM_LAT;
            end
          end else begin
            i_r <= i_r + 1;
          end
        end
        FLUSH: if (drain_r != 4'd0) drain_r <= drain_r - 4'd1;
        BARRETT: begin
          barrett_j <= barrett_j + 1;
          if (barrett_j == 9'd255) drain_r <= 4'd4;
        end
        BFLUSH: if (drain_r != 4'd0) drain_r <= drain_r - 4'd1;
        DONE: begin
          for (li = 0; li < 256; li = li + 1)
            r_out[16*li +: 16] <= r_mem[li];
          done <= 1'b1;
        end
        default: ;
      endcase
    end
  end

  always @(*) begin
    state_d = state_q;
    case (state_q)
      IDLE: if (start_i) state_d = LOAD_POLY;
      LOAD_POLY: state_d = RUN;
      RUN: begin
        if (i_r == 7'd63) begin
          if (poly_idx == 2'd2) state_d = FLUSH;
          else                  state_d = LOAD_POLY;
        end
      end
      FLUSH:   if (drain_r == 4'd0) state_d = BARRETT;
      BARRETT: if (barrett_j == 9'd255) state_d = BFLUSH;
      BFLUSH:  if (drain_r == 4'd0) state_d = DONE;
      DONE: state_d = IDLE;
      default: state_d = IDLE;
    endcase
  end

endmodule

module polyvec_basemul_acc (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start_i,
    input  wire [4095:0] a0_in, a1_in, a2_in,   // K=3 polys of vector a
    input  wire [4095:0] b0_in, b1_in, b2_in,   // K=3 polys of vector b
    output wire [4095:0] r_out,
    output wire           done
);
  generate
    if (`PQC_BM_G == 0) begin : g_serial
      polyvec_basemul_acc_serial u_bm (
        .clk(clk), .rst_n(rst_n), .start_i(start_i),
        .a0_in(a0_in), .a1_in(a1_in), .a2_in(a2_in),
        .b0_in(b0_in), .b1_in(b1_in), .b2_in(b2_in),
        .r_out(r_out), .done(done));
    end else begin : g_par
      polyvec_basemul_acc_par #(.G(`PQC_BM_G)) u_bm (
        .clk(clk), .rst_n(rst_n), .start_i(start_i),
        .a0_in(a0_in), .a1_in(a1_in), .a2_in(a2_in),
        .b0_in(b0_in), .b1_in(b1_in), .b2_in(b2_in),
        .r_out(r_out), .done(done));
    end
  endgenerate
endmodule

// One basemul() pair for coefficient group i (chunks [4i,4i+1] with
// +zeta and [4i+2,4i+3] with -zeta), exactly as in the serial datapath:
//   r0 = fqmul(fqmul(a1,b1), zeta) + fqmul(a0,b0);  r1 = fqmul(a0,b1) + fqmul(a1,b0)
module polyvec_basemul_acc_par #(
    parameter integer G = 1    // coefficient groups per cycle, power of two 1..64
) (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start_i,
    input  wire [4095:0] a0_in, a1_in, a2_in,
    input  wire [4095:0] b0_in, b1_in, b2_in,
    output reg  [4095:0] r_out,
    output reg            done
);

  reg signed [15:0] zetas [0:127];
  initial begin
    zetas[0]=-1044;  zetas[1]=-758;   zetas[2]=-359;   zetas[3]=-1517;
    zetas[4]=1493;   zetas[5]=1422;   zetas[6]=287;    zetas[7]=202;
    zetas[8]=-171;   zetas[9]=622;    zetas[10]=1577;  zetas[11]=182;
    zetas[12]=962;   zetas[13]=-1202; zetas[14]=-1474; zetas[15]=1468;
    zetas[16]=573;   zetas[17]=-1325; zetas[18]=264;   zetas[19]=383;
    zetas[20]=-829;  zetas[21]=1458;  zetas[22]=-1602; zetas[23]=-130;
    zetas[24]=-681;  zetas[25]=1017;  zetas[26]=732;   zetas[27]=608;
    zetas[28]=-1542; zetas[29]=411;   zetas[30]=-205;  zetas[31]=-1571;
    zetas[32]=1223;  zetas[33]=652;   zetas[34]=-552;  zetas[35]=1015;
    zetas[36]=-1293; zetas[37]=1491;  zetas[38]=-282;  zetas[39]=-1544;
    zetas[40]=516;   zetas[41]=-8;    zetas[42]=-320;  zetas[43]=-666;
    zetas[44]=-1618; zetas[45]=-1162; zetas[46]=126;   zetas[47]=1469;
    zetas[48]=-853;  zetas[49]=-90;   zetas[50]=-271;  zetas[51]=830;
    zetas[52]=107;   zetas[53]=-1421; zetas[54]=-247;  zetas[55]=-951;
    zetas[56]=-398;  zetas[57]=961;   zetas[58]=-1508; zetas[59]=-725;
    zetas[60]=448;   zetas[61]=-1065; zetas[62]=677;   zetas[63]=-1275;
    zetas[64]=-1103; zetas[65]=430;   zetas[66]=555;   zetas[67]=843;
    zetas[68]=-1251; zetas[69]=871;   zetas[70]=1550;  zetas[71]=105;
    zetas[72]=422;   zetas[73]=587;   zetas[74]=177;   zetas[75]=-235;
    zetas[76]=-291;  zetas[77]=-460;  zetas[78]=1574;  zetas[79]=1653;
    zetas[80]=-246;  zetas[81]=778;   zetas[82]=1159;  zetas[83]=-147;
    zetas[84]=-777;  zetas[85]=1483;  zetas[86]=-602;  zetas[87]=1119;
    zetas[88]=-1590; zetas[89]=644;   zetas[90]=-872;  zetas[91]=349;
    zetas[92]=418;   zetas[93]=329;   zetas[94]=-156;  zetas[95]=-75;
    zetas[96]=817;   zetas[97]=1097;  zetas[98]=603;   zetas[99]=610;
    zetas[100]=1322; zetas[101]=-1285;zetas[102]=-1465;zetas[103]=384;
    zetas[104]=-1215;zetas[105]=-136; zetas[106]=1218; zetas[107]=-1335;
    zetas[108]=-874; zetas[109]=220;  zetas[110]=-1187;zetas[111]=-1659;
    zetas[112]=-1185;zetas[113]=-1530;zetas[114]=-1278;zetas[115]=794;
    zetas[116]=-1510;zetas[117]=-854; zetas[118]=-870; zetas[119]=478;
    zetas[120]=-108; zetas[121]=-308; zetas[122]=996;  zetas[123]=991;
    zetas[124]=958;  zetas[125]=-1460;zetas[126]=1522; zetas[127]=1628;
  end

  // The operand buses are held stable by the caller for the whole
  // operation, so they are read in place rather than copied in.
  wire [4095:0] av [0:2];
  wire [4095:0] bv [0:2];
  assign av[0] = a0_in; assign av[1] = a1_in; assign av[2] = a2_in;
  assign bv[0] = b0_in; assign bv[1] = b1_in; assign bv[2] = b2_in;

  reg [6:0] i_r;                       // first group of this cycle, steps by G
  wire [63:0] res [0:G-1];             // 4 reduced coefficients per group

  // Per group: three pipelined basemuls (7 cycles), the sum of the three
  // (1 cycle) and a pipelined Barrett reduction (3 cycles): PAR_LAT cycles
  // from the operands to the reduced coefficients.
  localparam integer PAR_LAT = 11;

  genvar gg, gk, gc;
  generate
    for (gg = 0; gg < G; gg = gg + 1) begin : g_grp
      wire [6:0] grp = i_r + gg;
      wire signed [15:0] zeta = zetas[64 + grp];
      wire signed [15:0] part [0:2][0:3];
      for (gk = 0; gk < 3; gk = gk + 1) begin : g_k
        basemul_group_p u_bm (
          .clk(clk),
          .a0(av[gk][16*(4*grp+0) +: 16]), .a1(av[gk][16*(4*grp+1) +: 16]),
          .a2(av[gk][16*(4*grp+2) +: 16]), .a3(av[gk][16*(4*grp+3) +: 16]),
          .b0(bv[gk][16*(4*grp+0) +: 16]), .b1(bv[gk][16*(4*grp+1) +: 16]),
          .b2(bv[gk][16*(4*grp+2) +: 16]), .b3(bv[gk][16*(4*grp+3) +: 16]),
          .zeta(zeta),
          .r0(part[gk][0]), .r1(part[gk][1]), .r2(part[gk][2]), .r3(part[gk][3]));
      end
      for (gc = 0; gc < 4; gc = gc + 1) begin : g_c
        reg signed [15:0] acc;
        always @(posedge clk) acc <= part[0][gc] + part[1][gc] + part[2][gc];
        wire signed [15:0] red;
        barrett_pipe u_red (.clk(clk), .a(acc), .r(red));
        assign res[gg][16*gc +: 16] = red;
      end
    end
  endgenerate

  typedef enum logic [2:0] {IDLE, RUN, FLUSH, DONE} state_e;
  state_e state_q;

  // group index and valid bit travel with the data
  reg [PAR_LAT-1:0] pv;
  reg [6:0]         pidx [0:PAR_LAT-1];
  reg [3:0]         drain_r;
  integer pi;
  wire issue_p = (state_q == RUN);

  wire last = (i_r == 7'd64 - G);

  integer gi;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) pv <= {PAR_LAT{1'b0}};
    else        pv <= {pv[PAR_LAT-2:0], issue_p};
  end
  always @(posedge clk) begin
    pidx[0] <= i_r;
    for (pi = 1; pi < PAR_LAT; pi = pi + 1) pidx[pi] <= pidx[pi-1];
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q <= IDLE;
      done    <= 1'b0;
      i_r     <= 7'd0;
      drain_r <= 4'd0;
    end else begin
      if (pv[PAR_LAT-1]) begin
        for (gi = 0; gi < G; gi = gi + 1)
          r_out[64*(pidx[PAR_LAT-1] + gi) +: 64] <= res[gi];
      end
      case (state_q)
        IDLE: begin
          done <= 1'b0;
          if (start_i) begin
            i_r     <= 7'd0;
            state_q <= RUN;
          end
        end
        RUN: begin
          if (last) begin
            state_q <= FLUSH;
            drain_r <= PAR_LAT;
          end else begin
            i_r <= i_r + G;
          end
        end
        FLUSH: begin
          if (drain_r == 4'd0) state_q <= DONE;
          else                 drain_r <= drain_r - 4'd1;
        end
        DONE: begin
          done    <= 1'b1;
          state_q <= IDLE;
        end
        default: state_q <= IDLE;
      endcase
    end
  end

endmodule
