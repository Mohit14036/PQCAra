`timescale 1ns/1ps
// indcpa_enc_arith.v -- orchestrates the ARITHMETIC pipeline of
// ref/indcpa.c's indcpa_enc() EXACTLY, chaining the already-
// independently-verified building blocks:
//
//   polyvec_ntt(&sp);                                        -- ntt_fwd.v + poly_barrett_pass.v (x3)
//   for i: b[i] = basemul_acc(at[i], sp)                      -- polyvec_basemul_acc.v (x3)
//   v = basemul_acc(pkpv, sp)                                 -- polyvec_basemul_acc.v (x1)
//   polyvec_invntt_tomont(&b); poly_invntt_tomont(&v);         -- ntt_inv.v (x4)
//   polyvec_add(&b,&b,&ep); poly_add(&v,&v,&epp); poly_add(&v,&v,&k);  -- poly_add.v
//   polyvec_reduce(&b); poly_reduce(&v);                       -- poly_barrett_pass.v (x4)
//
// Matrix generation (rej_uniform.v), noise sampling (CBD), message
// encoding (poly_frommsg.v), and public-key unpacking (polyvec_decompress-
// style unpack_pk) are already independently verified elsewhere; this
// module takes the real, already-computed transposed matrix at[3][3],
// public key pkpv[3] (NTT domain), message poly k, and pre-NTT noise
// sp/ep/epp as inputs, and orchestrates everything through to the final
// ciphertext polyvecs b[3] and v, reusing ONE shared instance of each
// sub-block.

module indcpa_enc_arith (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start_i,
    input  wire [4095:0] at00_in, at01_in, at02_in,
    input  wire [4095:0] at10_in, at11_in, at12_in,
    input  wire [4095:0] at20_in, at21_in, at22_in,
    input  wire [4095:0] pkpv0_in, pkpv1_in, pkpv2_in,
    input  wire [4095:0] k_in,
    input  wire [4095:0] sp0_in, sp1_in, sp2_in,
    input  wire [4095:0] ep0_in, ep1_in, ep2_in,
    input  wire [4095:0] epp_in,
    output reg  [4095:0] sp_ntt0_out, sp_ntt1_out, sp_ntt2_out,  // checkpoint
    output reg  [4095:0] b0_out, b1_out, b2_out,
    output reg  [4095:0] v_out,
    output reg            done
);

  // ---- shared sub-block instances ----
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

  reg  [4095:0] add_a, add_b; reg add_start; wire [4095:0] add_out; wire add_done;
  poly_add u_add (.clk(clk), .rst_n(rst_n), .start_i(add_start),
                   .a_in(add_a), .b_in(add_b), .coeffs_out(add_out), .done(add_done));

  reg  [4095:0] bp_in; reg bp_start; wire [4095:0] bp_out; wire bp_done;
  poly_barrett_pass u_bp (.clk(clk), .rst_n(rst_n), .start_i(bp_start),
                           .coeffs_in(bp_in), .coeffs_out(bp_out), .done(bp_done));

  // ---- storage ----
  reg [4095:0] at_mem [0:2][0:2];
  reg [4095:0] pkpv_mem [0:2];
  reg [4095:0] sp_ntt_r [0:2];
  reg [4095:0] b_raw_r  [0:2];   // post basemul
  reg [4095:0] v_raw_r;
  reg [4095:0] b_inv_r  [0:2];   // post invntt
  reg [4095:0] v_inv_r;
  reg [4095:0] b_add_r  [0:2];   // post add ep
  reg [4095:0] v_add_r;          // post add epp + k
  reg [4095:0] ntt_raw_r;        // scratch for ntt/invntt output pending barrett
  reg [1:0] idx;

  typedef enum logic [5:0] {
    IDLE,
    NTT_SP_GO, NTT_SP_WAIT, NTT_SP_BR_GO, NTT_SP_BR_WAIT,
    BMROW_GO, BMROW_WAIT,
    BMV_GO, BMV_WAIT,
    INVB_GO, INVB_WAIT,
    INVV_GO, INVV_WAIT,
    ADDB_GO, ADDB_WAIT,
    ADDV1_GO, ADDV1_WAIT,
    ADDV2_GO, ADDV2_WAIT,
    BRB_GO, BRB_WAIT,
    BRV_GO, BRV_WAIT,
    FINISH
  } state_e;
  state_e state_q, state_d;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q <= IDLE; done <= 1'b0; idx <= 2'd0;
      ntt_start <= 1'b0; inv_start <= 1'b0; bm_start <= 1'b0;
      add_start <= 1'b0; bp_start <= 1'b0;
    end else begin
      state_q <= state_d;
      ntt_start <= 1'b0; inv_start <= 1'b0; bm_start <= 1'b0;
      add_start <= 1'b0; bp_start <= 1'b0;

      case (state_q)
        IDLE: begin
          done <= 1'b0;
          if (start_i) begin
            at_mem[0][0] <= at00_in; at_mem[0][1] <= at01_in; at_mem[0][2] <= at02_in;
            at_mem[1][0] <= at10_in; at_mem[1][1] <= at11_in; at_mem[1][2] <= at12_in;
            at_mem[2][0] <= at20_in; at_mem[2][1] <= at21_in; at_mem[2][2] <= at22_in;
            pkpv_mem[0] <= pkpv0_in; pkpv_mem[1] <= pkpv1_in; pkpv_mem[2] <= pkpv2_in;
            idx <= 2'd0;
          end
        end

        // ---- NTT(sp) + barrett, x3 ----
        NTT_SP_GO: begin
          ntt_in <= (idx==0) ? sp0_in : (idx==1) ? sp1_in : sp2_in;
          ntt_start <= 1'b1;
        end
        NTT_SP_WAIT: if (ntt_done) ntt_raw_r <= ntt_out;
        NTT_SP_BR_GO: begin bp_in <= ntt_raw_r; bp_start <= 1'b1; end
        NTT_SP_BR_WAIT: begin
          if (bp_done) begin
            sp_ntt_r[idx] <= bp_out;
            if (idx == 2'd2) idx <= 2'd0; else idx <= idx + 1;
          end
        end

        // ---- matrix-vector basemul, one row per idx, x3 ----
        BMROW_GO: begin
          bm_a0 <= at_mem[idx][0]; bm_a1 <= at_mem[idx][1]; bm_a2 <= at_mem[idx][2];
          bm_b0 <= sp_ntt_r[0]; bm_b1 <= sp_ntt_r[1]; bm_b2 <= sp_ntt_r[2];
          bm_start <= 1'b1;
        end
        BMROW_WAIT: begin
          if (bm_done) begin
            b_raw_r[idx] <= bm_out;
            if (idx == 2'd2) idx <= 2'd0; else idx <= idx + 1;
          end
        end

        // ---- v = basemul(pkpv, sp) ----
        BMV_GO: begin
          bm_a0 <= pkpv_mem[0]; bm_a1 <= pkpv_mem[1]; bm_a2 <= pkpv_mem[2];
          bm_b0 <= sp_ntt_r[0]; bm_b1 <= sp_ntt_r[1]; bm_b2 <= sp_ntt_r[2];
          bm_start <= 1'b1;
        end
        BMV_WAIT: if (bm_done) v_raw_r <= bm_out;

        // ---- invntt(b[i]), x3 ----
        INVB_GO: begin inv_in <= b_raw_r[idx]; inv_start <= 1'b1; end
        INVB_WAIT: begin
          if (inv_done) begin
            b_inv_r[idx] <= inv_out;
            if (idx == 2'd2) idx <= 2'd0; else idx <= idx + 1;
          end
        end

        // ---- invntt(v) ----
        INVV_GO: begin inv_in <= v_raw_r; inv_start <= 1'b1; end
        INVV_WAIT: if (inv_done) v_inv_r <= inv_out;

        // ---- b[i] += ep[i], x3 ----
        ADDB_GO: begin
          add_a <= b_inv_r[idx];
          add_b <= (idx==0) ? ep0_in : (idx==1) ? ep1_in : ep2_in;
          add_start <= 1'b1;
        end
        ADDB_WAIT: begin
          if (add_done) begin
            b_add_r[idx] <= add_out;
            if (idx == 2'd2) idx <= 2'd0; else idx <= idx + 1;
          end
        end

        // ---- v += epp ----
        ADDV1_GO: begin add_a <= v_inv_r; add_b <= epp_in; add_start <= 1'b1; end
        ADDV1_WAIT: if (add_done) v_add_r <= add_out;

        // ---- v += k ----
        ADDV2_GO: begin add_a <= v_add_r; add_b <= k_in; add_start <= 1'b1; end
        ADDV2_WAIT: if (add_done) v_add_r <= add_out;

        // ---- barrett-reduce b[i], x3 ----
        BRB_GO: begin bp_in <= b_add_r[idx]; bp_start <= 1'b1; end
        BRB_WAIT: begin
          if (bp_done) begin
            b_add_r[idx] <= bp_out;  // reuse storage
            if (idx == 2'd2) idx <= 2'd0; else idx <= idx + 1;
          end
        end

        // ---- barrett-reduce v ----
        BRV_GO: begin bp_in <= v_add_r; bp_start <= 1'b1; end
        BRV_WAIT: if (bp_done) v_add_r <= bp_out;

        FINISH: begin
          sp_ntt0_out <= sp_ntt_r[0]; sp_ntt1_out <= sp_ntt_r[1]; sp_ntt2_out <= sp_ntt_r[2];
          b0_out <= b_add_r[0]; b1_out <= b_add_r[1]; b2_out <= b_add_r[2];
          v_out  <= v_add_r;
          done <= 1'b1;
        end
        default: ;
      endcase
    end
  end

  always @(*) begin
    state_d = state_q;
    case (state_q)
      IDLE: if (start_i) state_d = NTT_SP_GO;

      NTT_SP_GO:      state_d = NTT_SP_WAIT;
      NTT_SP_WAIT:    if (ntt_done) state_d = NTT_SP_BR_GO;
      NTT_SP_BR_GO:   state_d = NTT_SP_BR_WAIT;
      NTT_SP_BR_WAIT: if (bp_done) begin
                        if (idx == 2'd2) state_d = BMROW_GO;
                        else              state_d = NTT_SP_GO;
                      end

      BMROW_GO:   state_d = BMROW_WAIT;
      BMROW_WAIT: if (bm_done) begin
                    if (idx == 2'd2) state_d = BMV_GO;
                    else              state_d = BMROW_GO;
                  end

      BMV_GO:   state_d = BMV_WAIT;
      BMV_WAIT: if (bm_done) state_d = INVB_GO;

      INVB_GO:   state_d = INVB_WAIT;
      INVB_WAIT: if (inv_done) begin
                   if (idx == 2'd2) state_d = INVV_GO;
                   else              state_d = INVB_GO;
                 end

      INVV_GO:   state_d = INVV_WAIT;
      INVV_WAIT: if (inv_done) state_d = ADDB_GO;

      ADDB_GO:   state_d = ADDB_WAIT;
      ADDB_WAIT: if (add_done) begin
                   if (idx == 2'd2) state_d = ADDV1_GO;
                   else              state_d = ADDB_GO;
                 end

      ADDV1_GO:   state_d = ADDV1_WAIT;
      ADDV1_WAIT: if (add_done) state_d = ADDV2_GO;

      ADDV2_GO:   state_d = ADDV2_WAIT;
      ADDV2_WAIT: if (add_done) state_d = BRB_GO;

      BRB_GO:   state_d = BRB_WAIT;
      BRB_WAIT: if (bp_done) begin
                  if (idx == 2'd2) state_d = BRV_GO;
                  else              state_d = BRB_GO;
                end

      BRV_GO:   state_d = BRV_WAIT;
      BRV_WAIT: if (bp_done) state_d = FINISH;

      FINISH: state_d = IDLE;
      default: state_d = IDLE;
    endcase
  end

endmodule
