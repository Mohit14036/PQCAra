`timescale 1ns/1ps
`include "pqc_config.vh"
// ntt_inv.v -- Kyber's inverse NTT (Gentleman-Sande) with the final scaling
// pass, bit-exact with ref/ntt.c's invntt() (see ntt_inv_dyn.v for the
// reference loop).
//
// Wrapper: with few butterflies per cycle (NBF < 8) the variable-address
// implementation in ntt_inv_dyn.v is small enough; with more, this file's
// fixed-wiring implementation is used (ntt_inv_static).
//
// ntt_inv_static: NBF butterflies per cycle, 128/NBF steps per layer, 7
// layers, then a scaling pass of 256/NBF steps -- the same schedule and cycle
// count as ntt_inv_dyn. Which two coefficients a given butterfly touches is
// fixed once the layer and the step within the layer are known, so every
// read and write address below is an elaboration-time constant: a butterfly
// input is picked from a short list of fixed registers by the step counter,
// and each coefficient register is written from at most 7 fixed sources (one
// per layer) plus the scaling pass. That replaces the 256-way variable
// address multiplexers (and 32 write-address decoders) of the straightforward
// version, which dominated the area. The scaling pass reuses the butterfly
// multipliers (operands F and the coefficient).

module ntt_inv #(
    parameter integer NBF = `PQC_NTT_BF
) (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start_i,
    input  wire [4095:0] coeffs_in,
    output wire [4095:0] coeffs_out,
    output wire          done
);
  generate
    if (NBF >= 8) begin : g_static
      ntt_inv_static #(.NBF(NBF)) u_blk (.clk(clk), .rst_n(rst_n), .start_i(start_i),
          .coeffs_in(coeffs_in), .coeffs_out(coeffs_out), .done(done));
    end else begin : g_dyn
      wire [4095:0] co;  wire dn;
      ntt_inv_dyn #(.NBF(NBF)) u_blk (.clk(clk), .rst_n(rst_n), .start_i(start_i),
          .coeffs_in(coeffs_in), .coeffs_out(co), .done(dn));
      assign coeffs_out = co;
      assign done       = dn;
    end
  endgenerate
endmodule

module ntt_inv_static #(
    parameter integer NBF = 16
) (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start_i,
    input  wire [4095:0] coeffs_in,
    output reg  [4095:0] coeffs_out,
    output reg           done
);
  localparam integer SS  = 128 / NBF;   // steps per layer
  localparam integer NSC = 256 / NBF;   // steps in the scaling pass
  localparam signed [15:0] F = 16'sd1441;

  // zetas[idx] of the reference (idx 0..127)
  function signed [15:0] zeta_val(input [6:0] idx);
    case (idx)
        7'd0: zeta_val = -1044;
        7'd1: zeta_val = -758;
        7'd2: zeta_val = -359;
        7'd3: zeta_val = -1517;
        7'd4: zeta_val = 1493;
        7'd5: zeta_val = 1422;
        7'd6: zeta_val = 287;
        7'd7: zeta_val = 202;
        7'd8: zeta_val = -171;
        7'd9: zeta_val = 622;
        7'd10: zeta_val = 1577;
        7'd11: zeta_val = 182;
        7'd12: zeta_val = 962;
        7'd13: zeta_val = -1202;
        7'd14: zeta_val = -1474;
        7'd15: zeta_val = 1468;
        7'd16: zeta_val = 573;
        7'd17: zeta_val = -1325;
        7'd18: zeta_val = 264;
        7'd19: zeta_val = 383;
        7'd20: zeta_val = -829;
        7'd21: zeta_val = 1458;
        7'd22: zeta_val = -1602;
        7'd23: zeta_val = -130;
        7'd24: zeta_val = -681;
        7'd25: zeta_val = 1017;
        7'd26: zeta_val = 732;
        7'd27: zeta_val = 608;
        7'd28: zeta_val = -1542;
        7'd29: zeta_val = 411;
        7'd30: zeta_val = -205;
        7'd31: zeta_val = -1571;
        7'd32: zeta_val = 1223;
        7'd33: zeta_val = 652;
        7'd34: zeta_val = -552;
        7'd35: zeta_val = 1015;
        7'd36: zeta_val = -1293;
        7'd37: zeta_val = 1491;
        7'd38: zeta_val = -282;
        7'd39: zeta_val = -1544;
        7'd40: zeta_val = 516;
        7'd41: zeta_val = -8;
        7'd42: zeta_val = -320;
        7'd43: zeta_val = -666;
        7'd44: zeta_val = -1618;
        7'd45: zeta_val = -1162;
        7'd46: zeta_val = 126;
        7'd47: zeta_val = 1469;
        7'd48: zeta_val = -853;
        7'd49: zeta_val = -90;
        7'd50: zeta_val = -271;
        7'd51: zeta_val = 830;
        7'd52: zeta_val = 107;
        7'd53: zeta_val = -1421;
        7'd54: zeta_val = -247;
        7'd55: zeta_val = -951;
        7'd56: zeta_val = -398;
        7'd57: zeta_val = 961;
        7'd58: zeta_val = -1508;
        7'd59: zeta_val = -725;
        7'd60: zeta_val = 448;
        7'd61: zeta_val = -1065;
        7'd62: zeta_val = 677;
        7'd63: zeta_val = -1275;
        7'd64: zeta_val = -1103;
        7'd65: zeta_val = 430;
        7'd66: zeta_val = 555;
        7'd67: zeta_val = 843;
        7'd68: zeta_val = -1251;
        7'd69: zeta_val = 871;
        7'd70: zeta_val = 1550;
        7'd71: zeta_val = 105;
        7'd72: zeta_val = 422;
        7'd73: zeta_val = 587;
        7'd74: zeta_val = 177;
        7'd75: zeta_val = -235;
        7'd76: zeta_val = -291;
        7'd77: zeta_val = -460;
        7'd78: zeta_val = 1574;
        7'd79: zeta_val = 1653;
        7'd80: zeta_val = -246;
        7'd81: zeta_val = 778;
        7'd82: zeta_val = 1159;
        7'd83: zeta_val = -147;
        7'd84: zeta_val = -777;
        7'd85: zeta_val = 1483;
        7'd86: zeta_val = -602;
        7'd87: zeta_val = 1119;
        7'd88: zeta_val = -1590;
        7'd89: zeta_val = 644;
        7'd90: zeta_val = -872;
        7'd91: zeta_val = 349;
        7'd92: zeta_val = 418;
        7'd93: zeta_val = 329;
        7'd94: zeta_val = -156;
        7'd95: zeta_val = -75;
        7'd96: zeta_val = 817;
        7'd97: zeta_val = 1097;
        7'd98: zeta_val = 603;
        7'd99: zeta_val = 610;
        7'd100: zeta_val = 1322;
        7'd101: zeta_val = -1285;
        7'd102: zeta_val = -1465;
        7'd103: zeta_val = 384;
        7'd104: zeta_val = -1215;
        7'd105: zeta_val = -136;
        7'd106: zeta_val = 1218;
        7'd107: zeta_val = -1335;
        7'd108: zeta_val = -874;
        7'd109: zeta_val = 220;
        7'd110: zeta_val = -1187;
        7'd111: zeta_val = -1659;
        7'd112: zeta_val = -1185;
        7'd113: zeta_val = -1530;
        7'd114: zeta_val = -1278;
        7'd115: zeta_val = 794;
        7'd116: zeta_val = -1510;
        7'd117: zeta_val = -854;
        7'd118: zeta_val = -870;
        7'd119: zeta_val = 478;
        7'd120: zeta_val = -108;
        7'd121: zeta_val = -308;
        7'd122: zeta_val = 996;
        7'd123: zeta_val = 991;
        7'd124: zeta_val = 958;
        7'd125: zeta_val = -1460;
        7'd126: zeta_val = 1522;
        7'd127: zeta_val = 1628;
      default: zeta_val = 16'sd0;
    endcase
  endfunction

  // Layer l (0..6) works on pairs (j, j+len), len = 2 << l; butterflies of a
  // layer are numbered b = 0..127 as in ntt_inv_dyn:
  //   blk = b / len,  off = b % len,  j = blk*2*len + off,  k = (128 >> l) - 1 - blk
  function integer f_len(input integer l);  f_len = 2 << l; endfunction
  function integer f_jlo(input integer l, input integer b);
    f_jlo = (b / f_len(l)) * 2 * f_len(l) + (b % f_len(l));
  endfunction
  function integer f_k(input integer l, input integer b);
    f_k = (128 >> l) - 1 - (b / f_len(l));
  endfunction
  // For coefficient a in layer l: the butterfly it belongs to and whether it is the upper one
  function integer f_hi(input integer l, input integer a);
    f_hi = ((a % (2 * f_len(l))) >= f_len(l)) ? 1 : 0;
  endfunction
  function integer f_b(input integer l, input integer a);
    f_b = (a / (2 * f_len(l))) * f_len(l) + (a % f_len(l));
  endfunction

  reg signed [15:0] r [0:255];
  reg [2:0] layer_r;                 // 0..6
  reg [7:0] sub_r;                   // step within the layer, 0..SS-1
  reg [7:0] step_r;                  // layer_r * SS + sub_r
  reg [7:0] scale_r;                 // step of the scaling pass

  typedef enum logic [2:0] {IDLE, RUN, SCALE, FLUSH, DONE} state_e;
  state_e state_q, state_d;

  // Pipelined datapath (4 register stages per slot):
  //   s0: operands picked from the coefficient registers (a, b, rj+rjl)
  //   s1: a*b                              Barrett: v*sum
  //   s2: t = (int16)prod * QINV           Barrett: rounded quotient
  //   s3: (prod - t*Q) >> 16               Barrett: sum - quotient*Q
  // Butterflies of one layer touch disjoint coefficients and flow through
  // back to back; the next layer (and the scaling pass) waits PIPE_DEPTH
  // cycles for the last write-back. The write control (layer step / scale step)
  // is delayed along with the data.
  localparam integer PIPE_DEPTH = 4;
  localparam signed [15:0] QINV = -16'sd3327;
  localparam signed [15:0] BV   = 16'sd20159;
  reg [2:0] drain_r;                  // idle cycles left before the next phase may read
  wire      issue_run = (state_q == RUN)   && (drain_r == 3'd0);
  wire      issue_sc  = (state_q == SCALE) && (drain_r == 3'd0);
  reg [3:0] ctl_run, ctl_sc;          // per-stage valid, butterfly / scaling
  reg [7:0] ctl_step  [0:3];
  reg [7:0] ctl_scale [0:3];
  wire      w_run   = ctl_run[3];
  wire      w_sc    = ctl_sc[3];
  wire [7:0] w_step  = ctl_step[3];
  wire [7:0] w_scale = ctl_scale[3];
  // Same control one stage earlier: the per-coefficient write enables are
  // decoded from it and registered, so each register's enable comes from a
  // local flip-flop instead of a 256-way decode of the step counter.
  wire      e_run   = ctl_run[2];
  wire      e_sc    = ctl_sc[2];
  wire [7:0] e_step  = ctl_step[2];
  wire [7:0] e_scale = ctl_scale[2];
  integer ci;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ctl_run <= 4'd0;
      ctl_sc  <= 4'd0;
    end else begin
      ctl_run <= {ctl_run[2:0], issue_run};
      ctl_sc  <= {ctl_sc[2:0],  issue_sc};
    end
  end
  always @(posedge clk) begin
    ctl_step[0] <= step_r;   ctl_scale[0] <= scale_r;
    for (ci = 1; ci < 4; ci = ci + 1) begin
      ctl_step[ci]  <= ctl_step[ci-1];
      ctl_scale[ci] <= ctl_scale[ci-1];
    end
  end

  wire signed [15:0] blo [0:NBF-1];  // new r[j]
  wire signed [15:0] mo  [0:NBF-1];  // new r[j+len] (RUN) or scaled coefficient (SCALE)

  genvar gb, gl, gs, ga;
  generate
    for (gb = 0; gb < NBF; gb = gb + 1) begin : g_bf
      // Fixed candidates, one per (layer, step)
      wire signed [15:0] rj_c   [0:7*SS-1];
      wire signed [15:0] rjl_c  [0:7*SS-1];
      wire signed [15:0] zeta_c [0:7*SS-1];
      for (gl = 0; gl < 7; gl = gl + 1) begin : g_l
        for (gs = 0; gs < SS; gs = gs + 1) begin : g_s
          localparam integer B = gs * NBF + gb;
          assign rj_c  [gl*SS + gs] = r[f_jlo(gl, B)];
          assign rjl_c [gl*SS + gs] = r[f_jlo(gl, B) + f_len(gl)];
          assign zeta_c[gl*SS + gs] = zeta_val(f_k(gl, B));
        end
      end
      wire signed [15:0] sc_c [0:NSC-1];
      for (gs = 0; gs < NSC; gs = gs + 1) begin : g_sc
        assign sc_c[gs] = r[gs * NBF + gb];
      end

      wire signed [15:0] rj       = rj_c  [step_r];
      wire signed [15:0] rjl      = rjl_c [step_r];
      wire signed [15:0] zeta     = zeta_c[step_r];
      wire signed [15:0] scale_in = sc_c  [scale_r];

      // Stage registers for this slot
      reg signed [15:0] s0_sum, s0_a, s0_b;
      reg signed [31:0] s1_prod, s1_bprod;
      reg signed [15:0] s1_sum;
      reg signed [31:0] s2_prod;
      reg signed [15:0] s2_t, s2_sum, s2_q;
      reg signed [15:0] s3_mo, s3_blo;
      wire signed [31:0] p_t   = s1_prod[15:0] * QINV;
      wire signed [31:0] bsh   = (s1_bprod + 32'sd33554432) >>> 26;
      wire signed [31:0] tq    = s2_t * 32'sd3329;
      wire signed [31:0] df    = s2_prod - tq;
      wire signed [31:0] bfull = s2_q * 32'sd3329;

      // One multiplier per slot, shared by the butterflies and the scaling pass
      wire signed [15:0] diff  = rjl - rj;
      wire signed [16:0] sum_ext = rj + rjl;
      always @(posedge clk) begin
        s0_sum  <= sum_ext[15:0];
        s0_a    <= (state_q == SCALE) ? scale_in : zeta;
        s0_b    <= (state_q == SCALE) ? F        : diff;
        s1_prod <= s0_a * s0_b;
        s1_bprod<= BV * s0_sum;
        s1_sum  <= s0_sum;
        s2_prod <= s1_prod;
        s2_t    <= p_t[15:0];
        s2_q    <= bsh[15:0];
        s2_sum  <= s1_sum;
        s3_mo   <= df[31:16];
        s3_blo  <= s2_sum - bfull[15:0];
      end
      assign mo[gb]  = s3_mo;
      assign blo[gb] = s3_blo;
    end

    // Coefficient registers: each is written by at most one fixed source per layer
    for (ga = 0; ga < 256; ga = ga + 1) begin : g_r
      wire [6:0] hit_d;
      reg  [6:0] hit;                  // registered: aligned with the stage-3 data
      reg        sc_hit;
      wire signed [15:0] cand [0:6];
      for (gl = 0; gl < 7; gl = gl + 1) begin : g_l
        assign hit_d[gl] = e_run && (e_step == gl*SS + f_b(gl, ga) / NBF);
        assign cand[gl]  = f_hi(gl, ga) ? mo[f_b(gl, ga) % NBF] : blo[f_b(gl, ga) % NBF];
      end
      always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
          hit    <= 7'd0;
          sc_hit <= 1'b0;
        end else begin
          hit    <= hit_d;
          sc_hit <= e_sc && (e_scale == ga / NBF);
        end
      end
      reg signed [15:0] run_val;
      integer q;
      always @(*) begin
        run_val = 16'sd0;
        for (q = 0; q < 7; q = q + 1) if (hit[q]) run_val = cand[q];
      end
      always @(posedge clk) begin
        if (state_q == IDLE && start_i) r[ga] <= coeffs_in[16*ga +: 16];
        else if (|hit)                  r[ga] <= run_val;
        else if (sc_hit)                r[ga] <= mo[ga % NBF];
      end
    end
  endgenerate

  wire last_in_layer = (sub_r == SS - 1);
  integer li;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q <= IDLE;
      done    <= 1'b0;
      drain_r <= 3'd0;
    end else begin
      state_q <= state_d;
      case (state_q)
        IDLE: begin
          done <= 1'b0;
          if (start_i) begin
            layer_r <= 3'd0;  sub_r <= 8'd0;  step_r <= 8'd0;
            drain_r <= 3'd0;
          end
        end
        RUN: begin
          if (drain_r != 3'd0) drain_r <= drain_r - 3'd1;
          else begin
            step_r <= step_r + 8'd1;
            if (last_in_layer) begin
              layer_r <= layer_r + 3'd1;
              sub_r   <= 8'd0;
              drain_r <= PIPE_DEPTH;
              if (layer_r == 3'd6) scale_r <= 8'd0;   // move on to the scaling pass
            end else begin
              sub_r <= sub_r + 8'd1;
            end
          end
        end
        SCALE: begin
          if (drain_r != 3'd0) drain_r <= drain_r - 3'd1;
          else begin
            scale_r <= scale_r + 8'd1;
            if (scale_r == NSC - 1) drain_r <= PIPE_DEPTH;
          end
        end
        FLUSH: if (drain_r != 3'd0) drain_r <= drain_r - 3'd1;
        DONE: begin
          for (li = 0; li < 256; li = li + 1)
            coeffs_out[16*li +: 16] <= r[li];
          done <= 1'b1;
        end
        default: ;
      endcase
    end
  end

  always @(*) begin
    state_d = state_q;
    case (state_q)
      IDLE:  if (start_i) state_d = RUN;
      RUN:   if (drain_r == 3'd0 && last_in_layer && layer_r == 3'd6) state_d = SCALE;
      SCALE: if (drain_r == 3'd0 && scale_r == NSC - 1) state_d = FLUSH;
      FLUSH: if (drain_r == 3'd0) state_d = DONE;
      DONE:  state_d = IDLE;
      default: state_d = IDLE;
    endcase
  end
endmodule
