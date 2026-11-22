`timescale 1ns/1ps
// =============================================================
// kem_decaps_top.v -- complete ML-KEM-768 / Kyber-768 decapsulation with
// the Fujisaki-Okamoto implicit-rejection transform:
//   sk (2400 B), ct (1088 B)  ->  ss (32 B)
// Mirrors crypto_kem_dec() from the pq-crystals reference step by step:
//   1. skpv = polyvec_frombytes(sk[0..1151]);  pk = sk[1152..2335]
//      h = sk[2336..2367];  z = sk[2368..2399]
//   2. (b, v) = (polyvec_decompress(ct[0..959]), poly_decompress(ct[960..1087]))
//   3. m' = poly_tomsg( v - invNTT(skpv . NTT(b)) )           indcpa_dec_arith
//   4. kr' = SHA3-512(m' || h)
//   5. cmp = indcpa_enc(m', pk, coins = kr'[32..63])           kem_indcpa_enc_top
//   6. fail = (ct != cmp)                                      ct_verify
//   7. ss_rej = SHAKE256(z || ct)                              rkprf
//   8. ss = fail ? ss_rej : kr'[0..31]                         cmov_bytes
// Steps 6-8 are constant-time at RTL level (full-width XOR/OR tree and a
// mask select), but the control FSM takes the same path either way.
//
// reject_o is a VERIFICATION OBSERVABLE (1 = implicit-rejection path taken).
// A real deployment must not expose it.
// Byte convention for byte-vector ports: byte i is bits [8*i +: 8].
// =============================================================
module kem_decaps_top (
    input  wire              clk,
    input  wire              rst_n,
    input  wire              start_i,
    input  wire [8*2400-1:0] sk_in,
    input  wire [8*1088-1:0] ct_in,
    output reg  [255:0]      ss_out,
    output reg               reject_o,
    output reg               a_fail_o,
    output reg               done
);
  reg [8*2400-1:0] sk_r;
  reg [8*1088-1:0] ct_r;

  // ---- 1. unpack secret polyvec ----
  reg  fb_start; wire [4095:0] sk0, sk1, sk2; wire fb_done;
  polyvec_frombytes u_fb (.clk(clk), .rst_n(rst_n), .start_i(fb_start),
                          .bytes_in(sk_r[9215:0]), .a0_out(sk0), .a1_out(sk1), .a2_out(sk2),
                          .done(fb_done));
  reg [4095:0] skpv0, skpv1, skpv2;

  // ---- 2. decompress ciphertext ----
  reg  pvd_start; wire [4095:0] pb0, pb1, pb2; wire pvd_done;
  polyvec_decompress u_pvd (.clk(clk), .rst_n(rst_n), .start_i(pvd_start),
                            .bytes_in(ct_r[7679:0]), .r0_out(pb0), .r1_out(pb1), .r2_out(pb2),
                            .done(pvd_done));
  reg  pd_start; wire [4095:0] pv; wire pd_done;
  poly_decompress u_pd (.clk(clk), .rst_n(rst_n), .start_i(pd_start),
                        .bytes_in(ct_r[8*1088-1:8*960]), .coeffs_out(pv), .done(pd_done));
  reg [4095:0] b0_r, b1_r, b2_r, v_r;

  // ---- 3. IND-CPA decrypt ----
  reg  dec_start; wire dec_done; wire [4095:0] bn0, bn1, bn2, mp;
  indcpa_dec_arith u_dec (.clk(clk), .rst_n(rst_n), .start_i(dec_start),
                          .b0_in(b0_r), .b1_in(b1_r), .b2_in(b2_r), .v_in(v_r),
                          .skpv0_in(skpv0), .skpv1_in(skpv1), .skpv2_in(skpv2),
                          .b_ntt0_out(bn0), .b_ntt1_out(bn1), .b_ntt2_out(bn2),
                          .mp_out(mp), .done(dec_done));
  reg  tm_start; wire [255:0] tm_msg; wire tm_done;
  poly_tomsg u_tm (.clk(clk), .rst_n(rst_n), .start_i(tm_start), .coeffs_in(mp),
                   .msg_out(tm_msg), .done(tm_done));
  reg [255:0] mprime;

  // ---- 4. kr' = SHA3-512(m' || h) ----
  reg  [511:0] hg_in; reg hg_start; wire [511:0] hg_out; wire hg_done;
  keccak_sponge #(.RATE_BYTES(72), .IN_LEN(64), .OUT_LEN(64), .PAD_BYTE(8'h06))
      u_hg (.clk(clk), .rst_n(rst_n), .start_i(hg_start), .in_bytes(hg_in),
            .out_bytes(hg_out), .done(hg_done));
  reg [255:0] kprime, coins_r;

  // ---- 5. re-encrypt ----
  reg  ie_start; wire [8*1088-1:0] ie_ct; wire ie_fail, ie_done;
  kem_indcpa_enc_top u_ie (.clk(clk), .rst_n(rst_n), .start_i(ie_start),
                           .pk_in(sk_r[8*1152 +: 8*1184]), .m_in(mprime), .coins_in(coins_r),
                           .ct_out(ie_ct), .a_fail_o(ie_fail), .done(ie_done));
  reg [8*1088-1:0] cmp_r;

  // ---- 6. constant-time compare ----
  reg  cv_start; wire cv_fail, cv_done;
  ct_verify #(.CTBYTES(1088)) u_cv (.clk(clk), .rst_n(rst_n), .start_i(cv_start),
                                    .ct_a_in(ct_r), .ct_b_in(cmp_r),
                                    .fail_out(cv_fail), .done(cv_done));
  reg fail_r;

  // ---- 7. rejection key = SHAKE256(z || ct) ----
  reg  rk_start; wire [255:0] rk_out; wire rk_done;
  keccak_sponge #(.RATE_BYTES(136), .IN_LEN(32+1088), .OUT_LEN(32), .PAD_BYTE(8'h1F))
      u_rk (.clk(clk), .rst_n(rst_n), .start_i(rk_start),
            .in_bytes({ct_r, sk_r[8*2368 +: 256]}),      // byte0..31 = z, then ct
            .out_bytes(rk_out), .done(rk_done));

  // ---- 8. constant-time select: ss = fail ? rk : kr' ----
  reg  cm_start; wire [255:0] cm_out; wire cm_done;
  cmov_bytes #(.NBYTES(32)) u_cm (.clk(clk), .rst_n(rst_n), .start_i(cm_start),
                                  .r_in(rk_out), .x_in(kprime), .sel_in(!fail_r),
                                  .r_out(cm_out), .done(cm_done));

  // ---- control ----
  localparam [5:0]
      S_IDLE  = 6'd0,
      S_FB_GO = 6'd1,  S_FB_W  = 6'd2,
      S_PVD_GO= 6'd3,  S_PVD_W = 6'd4,
      S_PD_GO = 6'd5,  S_PD_W  = 6'd6,
      S_DEC_GO= 6'd7,  S_DEC_W = 6'd8,
      S_TM_GO = 6'd9,  S_TM_W  = 6'd10,
      S_HG_SET= 6'd11, S_HG_GO = 6'd12, S_HG_W = 6'd13,
      S_IE_GO = 6'd14, S_IE_W  = 6'd15,
      S_CV_GO = 6'd16, S_CV_W  = 6'd17,
      S_RK_GO = 6'd18, S_RK_W  = 6'd19,
      S_CM_GO = 6'd20, S_CM_W  = 6'd21,
      S_FIN   = 6'd22;
  reg [5:0] st;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; done <= 1'b0; a_fail_o <= 1'b0; reject_o <= 1'b0; ss_out <= 0;
      fb_start <= 0; pvd_start <= 0; pd_start <= 0; dec_start <= 0; tm_start <= 0;
      hg_start <= 0; ie_start <= 0; cv_start <= 0; rk_start <= 0; cm_start <= 0;
    end else begin
      fb_start <= 0; pvd_start <= 0; pd_start <= 0; dec_start <= 0; tm_start <= 0;
      hg_start <= 0; ie_start <= 0; cv_start <= 0; rk_start <= 0; cm_start <= 0;
      done <= 1'b0;
      case (st)
        S_IDLE: if (start_i) begin
          sk_r <= sk_in; ct_r <= ct_in; a_fail_o <= 1'b0; st <= S_FB_GO;
        end
        S_FB_GO:  begin fb_start <= 1; st <= S_FB_W; end
        S_FB_W:   if (fb_done) begin skpv0 <= sk0; skpv1 <= sk1; skpv2 <= sk2; st <= S_PVD_GO; end
        S_PVD_GO: begin pvd_start <= 1; st <= S_PVD_W; end
        S_PVD_W:  if (pvd_done) begin b0_r <= pb0; b1_r <= pb1; b2_r <= pb2; st <= S_PD_GO; end
        S_PD_GO:  begin pd_start <= 1; st <= S_PD_W; end
        S_PD_W:   if (pd_done) begin v_r <= pv; st <= S_DEC_GO; end
        S_DEC_GO: begin dec_start <= 1; st <= S_DEC_W; end
        S_DEC_W:  if (dec_done) st <= S_TM_GO;
        S_TM_GO:  begin tm_start <= 1; st <= S_TM_W; end
        S_TM_W:   if (tm_done) begin mprime <= tm_msg; st <= S_HG_SET; end
        S_HG_SET: begin hg_in <= {sk_r[8*2336 +: 256], mprime}; st <= S_HG_GO; end   // m' || h
        S_HG_GO:  begin hg_start <= 1; st <= S_HG_W; end
        S_HG_W: if (hg_done) begin
          kprime <= hg_out[255:0]; coins_r <= hg_out[511:256]; st <= S_IE_GO;
        end
        S_IE_GO:  begin ie_start <= 1; st <= S_IE_W; end
        S_IE_W:   if (ie_done) begin cmp_r <= ie_ct; if (ie_fail) a_fail_o <= 1'b1; st <= S_CV_GO; end
        S_CV_GO:  begin cv_start <= 1; st <= S_CV_W; end
        S_CV_W:   if (cv_done) begin fail_r <= cv_fail; st <= S_RK_GO; end
        S_RK_GO:  begin rk_start <= 1; st <= S_RK_W; end
        S_RK_W:   if (rk_done) st <= S_CM_GO;
        S_CM_GO:  begin cm_start <= 1; st <= S_CM_W; end
        S_CM_W: if (cm_done) begin ss_out <= cm_out; reject_o <= fail_r; st <= S_FIN; end
        S_FIN: begin done <= 1'b1; st <= S_IDLE; end
        default: st <= S_IDLE;
      endcase
    end
  end
endmodule
