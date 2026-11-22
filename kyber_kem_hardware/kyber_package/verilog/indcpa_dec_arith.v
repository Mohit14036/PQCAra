`timescale 1ns/1ps
// indcpa_dec_arith.v -- orchestrates the ARITHMETIC pipeline of
// ref/indcpa.c's indcpa_dec() EXACTLY:
//
//   polyvec_ntt(&b);                                  -- ntt_fwd.v + poly_barrett_pass.v (x3)
//   mp = basemul_acc(&skpv, &b);                       -- polyvec_basemul_acc.v
//   poly_invntt_tomont(&mp);                           -- ntt_inv.v
//   poly_sub(&mp, &v, &mp);                            -- poly_sub.v
//   poly_reduce(&mp);                                  -- poly_barrett_pass.v
//   poly_tomsg(m, &mp);                                -- poly_tomsg.v (already verified, task #9)
//
// Ciphertext unpacking (polyvec_decompress) and secret-key unpacking
// are already independently verified; this module takes the real,
// already-decompressed b[3]/v and skpv[3] as inputs and orchestrates
// through to the final message polynomial mp (poly_tomsg is applied
// by the caller/testbench, reusing the already-verified poly_tomsg.v).

module indcpa_dec_arith (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start_i,
    input  wire [4095:0] b0_in, b1_in, b2_in,
    input  wire [4095:0] v_in,
    input  wire [4095:0] skpv0_in, skpv1_in, skpv2_in,
    output reg  [4095:0] b_ntt0_out, b_ntt1_out, b_ntt2_out,  // checkpoint
    output reg  [4095:0] mp_out,
    output reg            done
);

  reg  [4095:0] ntt_in;  reg ntt_start;  wire [4095:0] ntt_out;  wire ntt_done;
  ntt_fwd u_ntt (.clk(clk), .rst_n(rst_n), .start_i(ntt_start),
                 .coeffs_in(ntt_in), .coeffs_out(ntt_out), .done(ntt_done));

  reg  [4095:0] inv_in; reg inv_start; wire [4095:0] inv_out; wire inv_done;
  ntt_inv u_inv (.clk(clk), .rst_n(rst_n), .start_i(inv_start),
                 .coeffs_in(inv_in), .coeffs_out(inv_out), .done(inv_done));

  reg  [4095:0] bm_a0,bm_a1,bm_a2,bm_b0,bm_b1,bm_b2; reg bm_start;
  wire [4095:0] bm_out; wire bm_done;
  polyvec_basemul_acc u_bm (.clk(clk), .rst_n(rst_n), .start_i(bm_start),
                             .a0_in(bm_a0), .a1_in(bm_a1), .a2_in(bm_a2),
                             .b0_in(bm_b0), .b1_in(bm_b1), .b2_in(bm_b2),
                             .r_out(bm_out), .done(bm_done));

  reg  [4095:0] sub_a, sub_b; reg sub_start; wire [4095:0] sub_out; wire sub_done;
  poly_sub u_sub (.clk(clk), .rst_n(rst_n), .start_i(sub_start),
                   .a_in(sub_a), .b_in(sub_b), .coeffs_out(sub_out), .done(sub_done));

  reg  [4095:0] bp_in; reg bp_start; wire [4095:0] bp_out; wire bp_done;
  poly_barrett_pass u_bp (.clk(clk), .rst_n(rst_n), .start_i(bp_start),
                           .coeffs_in(bp_in), .coeffs_out(bp_out), .done(bp_done));

  reg [4095:0] b_mem [0:2];
  reg [4095:0] b_ntt_r [0:2];
  reg [4095:0] v_r;
  reg [4095:0] mp_r;
  reg [4095:0] ntt_raw_r;
  reg [1:0] idx;

  typedef enum logic [4:0] {
    IDLE,
    NTT_B_GO, NTT_B_WAIT, NTT_B_BR_GO, NTT_B_BR_WAIT,
    BM_GO, BM_WAIT,
    INV_GO, INV_WAIT,
    SUB_GO, SUB_WAIT,
    BR_GO, BR_WAIT,
    FINISH
  } state_e;
  state_e state_q, state_d;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q <= IDLE; done <= 1'b0; idx <= 2'd0;
      ntt_start <= 1'b0; inv_start <= 1'b0; bm_start <= 1'b0;
      sub_start <= 1'b0; bp_start <= 1'b0;
    end else begin
      state_q <= state_d;
      ntt_start <= 1'b0; inv_start <= 1'b0; bm_start <= 1'b0;
      sub_start <= 1'b0; bp_start <= 1'b0;

      case (state_q)
        IDLE: begin
          done <= 1'b0;
          if (start_i) begin
            b_mem[0] <= b0_in; b_mem[1] <= b1_in; b_mem[2] <= b2_in;
            v_r <= v_in;
            idx <= 2'd0;
          end
        end

        NTT_B_GO: begin ntt_in <= b_mem[idx]; ntt_start <= 1'b1; end
        NTT_B_WAIT: if (ntt_done) ntt_raw_r <= ntt_out;
        NTT_B_BR_GO: begin bp_in <= ntt_raw_r; bp_start <= 1'b1; end
        NTT_B_BR_WAIT: begin
          if (bp_done) begin
            b_ntt_r[idx] <= bp_out;
            if (idx == 2'd2) idx <= 2'd0; else idx <= idx + 1;
          end
        end

        BM_GO: begin
          bm_a0 <= skpv0_in; bm_a1 <= skpv1_in; bm_a2 <= skpv2_in;
          bm_b0 <= b_ntt_r[0]; bm_b1 <= b_ntt_r[1]; bm_b2 <= b_ntt_r[2];
          bm_start <= 1'b1;
        end
        BM_WAIT: if (bm_done) mp_r <= bm_out;

        INV_GO: begin inv_in <= mp_r; inv_start <= 1'b1; end
        INV_WAIT: if (inv_done) mp_r <= inv_out;

        SUB_GO: begin sub_a <= v_r; sub_b <= mp_r; sub_start <= 1'b1; end
        SUB_WAIT: if (sub_done) mp_r <= sub_out;

        BR_GO: begin bp_in <= mp_r; bp_start <= 1'b1; end
        BR_WAIT: if (bp_done) mp_r <= bp_out;

        FINISH: begin
          b_ntt0_out <= b_ntt_r[0]; b_ntt1_out <= b_ntt_r[1]; b_ntt2_out <= b_ntt_r[2];
          mp_out <= mp_r;
          done <= 1'b1;
        end
        default: ;
      endcase
    end
  end

  always @(*) begin
    state_d = state_q;
    case (state_q)
      IDLE: if (start_i) state_d = NTT_B_GO;

      NTT_B_GO:      state_d = NTT_B_WAIT;
      NTT_B_WAIT:    if (ntt_done) state_d = NTT_B_BR_GO;
      NTT_B_BR_GO:   state_d = NTT_B_BR_WAIT;
      NTT_B_BR_WAIT: if (bp_done) begin
                       if (idx == 2'd2) state_d = BM_GO;
                       else              state_d = NTT_B_GO;
                     end

      BM_GO:  state_d = BM_WAIT;
      BM_WAIT: if (bm_done) state_d = INV_GO;

      INV_GO:  state_d = INV_WAIT;
      INV_WAIT: if (inv_done) state_d = SUB_GO;

      SUB_GO:  state_d = SUB_WAIT;
      SUB_WAIT: if (sub_done) state_d = BR_GO;

      BR_GO:  state_d = BR_WAIT;
      BR_WAIT: if (bp_done) state_d = FINISH;

      FINISH: state_d = IDLE;
      default: state_d = IDLE;
    endcase
  end

endmodule
