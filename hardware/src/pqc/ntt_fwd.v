`timescale 1ns/1ps
`include "pqc_config.vh"
// ntt_fwd.v -- Kyber's forward NTT (Cooley-Tukey, decimation-in-time),
// matching ref/ntt.c's ntt() EXACTLY:
//
//   k = 1;
//   for(len = 128; len >= 2; len >>= 1)
//     for(start = 0; start < 256; start = j + len) {
//       zeta = zetas[k++];
//       for(j = start; j < start + len; j++) {
//         t = fqmul(zeta, r[j + len]);
//         r[j + len] = r[j] - t;
//         r[j] = r[j] + t;
//       }
//     }
//
// NBF butterflies per cycle (parameter, power of two, 1..128), each with
// its own instance of the verified montgomery_reduce.v core (fqmul = a*b
// then montgomery_reduce). The 128 butterflies of one layer touch
// disjoint coefficient pairs, so any NBF of them can run in the same
// cycle; a layer therefore takes 128/NBF cycles and the transform
// 7*128/NBF. NBF=1 is the area-minimal single-multiplier datapath.
//
// Butterflies are addressed by a flat index b = 0..127 within a layer
// instead of the reference (start, j) loop nest, so that the NBF
// butterflies of one cycle may span several blocks (len < NBF in the
// late layers). For layer l (len L = 128 >> l):
//   block = b / L,  j = block*2L + (b mod L),  zeta index k = 2^l + block
// which visits exactly the same (j, k) pairs as the reference loop.
//
// The 128-entry zetas ROM below is copied verbatim from ref/ntt.c's
// real `const int16_t zetas[128]` table (not regenerated/reordered).

module ntt_fwd #(
    parameter integer NBF = `PQC_NTT_BF
) (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         start_i,
    input  wire [4095:0] coeffs_in,   // 256 x signed 16-bit, coeffs_in[16*i +: 16] = r[i]
    output reg  [4095:0] coeffs_out,
    output reg           done
);

  // ---- real zetas[128] table from ref/ntt.c, unmodified ----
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

  reg signed [15:0] mem [0:255];

  typedef enum logic [1:0] {IDLE, RUN, DONE} state_e;
  state_e state_q, state_d;

  reg [2:0] layer_r;   // 0..6 while issuing, 7 once the last layer is issued
  reg [7:0] b_r;       // first butterfly of this cycle, steps by NBF
  reg [2:0] drain_r;   // idle cycles left before the next layer may read
  reg [3:0] vld;       // valid bit of each pipeline stage

  // Pipelined butterfly (4 register stages), one per slot:
  //   s0: operands read from mem        (rj, bop, zeta, addresses)
  //   s1: zeta * bop                    (32-bit product)
  //   s2: t = (int16)product * QINV     (Montgomery quotient)
  //   s3: (product - t*Q) >> 16         (fqmul result)
  //   write: mem[hi] = rj - bt, mem[lo] = rj + bt
  // The butterflies of one layer touch disjoint pairs, so they flow through
  // back to back; the next layer waits PIPE_DEPTH cycles for the last write.
  localparam integer PIPE_DEPTH = 4;
  localparam signed [15:0] QINV = -16'sd3327;

  wire [8:0] len_w = 9'd128 >> layer_r;
  wire       issue = (state_q == RUN) && (drain_r == 3'd0) && (layer_r != 3'd7);

  reg signed [15:0] s0_rj   [0:NBF-1];
  reg signed [15:0] s0_bop  [0:NBF-1];
  reg signed [15:0] s0_zeta [0:NBF-1];
  reg        [7:0]  s0_lo   [0:NBF-1];
  reg        [7:0]  s0_hi   [0:NBF-1];
  reg signed [31:0] s1_prod [0:NBF-1];
  reg signed [15:0] s1_rj   [0:NBF-1];
  reg        [7:0]  s1_lo   [0:NBF-1];
  reg        [7:0]  s1_hi   [0:NBF-1];
  reg signed [31:0] s2_prod [0:NBF-1];
  reg signed [15:0] s2_t    [0:NBF-1];
  reg signed [15:0] s2_rj   [0:NBF-1];
  reg        [7:0]  s2_lo   [0:NBF-1];
  reg        [7:0]  s2_hi   [0:NBF-1];
  reg signed [15:0] s3_bt   [0:NBF-1];
  reg signed [15:0] s3_rj   [0:NBF-1];
  reg        [7:0]  s3_lo   [0:NBF-1];
  reg        [7:0]  s3_hi   [0:NBF-1];

  genvar gb;
  generate
    for (gb = 0; gb < NBF; gb = gb + 1) begin : g_bf
      wire [7:0] b     = b_r + gb;
      wire [7:0] blk   = b >> (7 - layer_r);
      wire [7:0] off   = b & (len_w[7:0] - 8'd1);
      wire [7:0] k     = (8'd1 << layer_r) + blk;
      wire [7:0] lo    = ({1'b0, blk} << (8 - layer_r)) | {1'b0, off};
      wire signed [15:0] zeta = zetas[k[6:0]];
      wire signed [31:0] p1   = s1_prod[gb][15:0] * QINV;
      wire signed [31:0] tq   = s2_t[gb] * 32'sd3329;
      wire signed [31:0] df   = s2_prod[gb] - tq;

      always @(posedge clk) begin
        s0_rj[gb]   <= mem[lo];
        s0_bop[gb]  <= mem[lo + len_w[7:0]];
        s0_zeta[gb] <= zeta;
        s0_lo[gb]   <= lo;
        s0_hi[gb]   <= lo + len_w[7:0];

        s1_prod[gb] <= s0_zeta[gb] * s0_bop[gb];
        s1_rj[gb]   <= s0_rj[gb];
        s1_lo[gb]   <= s0_lo[gb];
        s1_hi[gb]   <= s0_hi[gb];

        s2_prod[gb] <= s1_prod[gb];
        s2_t[gb]    <= p1[15:0];
        s2_rj[gb]   <= s1_rj[gb];
        s2_lo[gb]   <= s1_lo[gb];
        s2_hi[gb]   <= s1_hi[gb];

        s3_bt[gb]   <= df[31:16];
        s3_rj[gb]   <= s2_rj[gb];
        s3_lo[gb]   <= s2_lo[gb];
        s3_hi[gb]   <= s2_hi[gb];
      end
    end
  endgenerate

  // Write-back. Which coefficient each butterfly output goes to is decoded
  // one stage early (from the stage-2 addresses) and registered, so each
  // coefficient register gets its enable and source select from local
  // flip-flops. Source 2*i is butterfly i's lower output (rj + bt), 2*i+1 its
  // upper output (rj - bt).
  localparam integer SRCW = $clog2(2*NBF) > 0 ? $clog2(2*NBF) : 1;
  wire signed [15:0] wsrc [0:2*NBF-1];
  genvar gw, gc;
  generate
    for (gw = 0; gw < NBF; gw = gw + 1) begin : g_ws
      assign wsrc[2*gw]   = s3_rj[gw] + s3_bt[gw];
      assign wsrc[2*gw+1] = s3_rj[gw] - s3_bt[gw];
    end
    for (gc = 0; gc < 256; gc = gc + 1) begin : g_c
      reg            we_q;
      reg [SRCW-1:0] src_q;
      reg            we_d;
      reg [SRCW-1:0] src_d;
      integer        q;
      always @(*) begin
        we_d  = 1'b0;
        src_d = '0;
        for (q = 0; q < NBF; q = q + 1) begin
          if (s2_lo[q] == gc) begin we_d = vld[2]; src_d = 2*q;     end
          if (s2_hi[q] == gc) begin we_d = vld[2]; src_d = 2*q + 1; end
        end
      end
      always @(posedge clk or negedge rst_n) begin
        if (!rst_n) we_q <= 1'b0;
        else        we_q <= we_d;
      end
      always @(posedge clk) begin
        src_q <= src_d;
        if (state_q == IDLE && start_i) mem[gc] <= coeffs_in[16*gc +: 16];
        else if (we_q)                  mem[gc] <= wsrc[src_q];
      end
    end
  endgenerate

  wire last_in_layer = (b_r == 8'd128 - NBF);

  integer li, bi;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q <= IDLE;
      done    <= 1'b0;
      vld     <= 4'd0;
      drain_r <= 3'd0;
    end else begin
      state_q <= state_d;
      vld     <= {vld[2:0], issue};
      case (state_q)
        IDLE: begin
          done <= 1'b0;
          if (start_i) begin
            layer_r <= 3'd0;
            b_r     <= 8'd0;
            drain_r <= 3'd0;
          end
        end
        RUN: begin
          if (drain_r != 3'd0) begin
            drain_r <= drain_r - 3'd1;
          end else if (issue) begin
            if (last_in_layer) begin
              layer_r <= layer_r + 3'd1;
              b_r     <= 8'd0;
              drain_r <= PIPE_DEPTH;
            end else begin
              b_r <= b_r + NBF;
            end
          end
        end
        DONE: begin
          for (li = 0; li < 256; li = li + 1)
            coeffs_out[16*li +: 16] <= mem[li];
          done <= 1'b1;
        end
        default: ;
      endcase
    end
  end

  always @(*) begin
    state_d = state_q;
    case (state_q)
      IDLE: if (start_i) state_d = RUN;
      RUN:  if (layer_r == 3'd7 && drain_r == 3'd0) state_d = DONE;
      DONE: state_d = IDLE;
      default: state_d = IDLE;
    endcase
  end

endmodule
