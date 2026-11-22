`timescale 1ns/1ps
// =============================================================
// kem_indcpa_enc_top.v -- complete IND-CPA encryption of ML-KEM-768 /
// Kyber-768 (ref/indcpa.c indcpa_enc()):
//   pk (1184 B), m (32 B), coins (32 B)  ->  ct (1088 B)
// Shared by kem_encaps_top.v (encapsulation) and kem_decaps_top.v
// (the FO re-encryption). Steps:
//   pkpv = polyvec_frombytes(pk[0..1151]);  seed = pk[1152..1183]
//   k    = poly_frommsg(m)
//   AT[i][j] = rej_uniform(SHAKE128(seed || i || j))      (transposed gen_matrix)
//   noise nonce 0..6 = CBD2(SHAKE256(coins || nonce)) -> sp[0..2], ep[0..2], epp
//   (b, v) = indcpa_enc_arith(AT, pkpv, k, sp, ep, epp)
//   ct = polyvec_compress(b) || poly_compress(v)
// Byte convention for byte-vector ports: byte i is bits [8*i +: 8].
// Inputs are sampled on start_i; they need not be held afterwards.
// See kem_keygen_top.v for the note on the fixed 5-block XOF window.
// =============================================================
module kem_indcpa_enc_top (
    input  wire              clk,
    input  wire              rst_n,
    input  wire              start_i,
    input  wire [8*1184-1:0] pk_in,
    input  wire [255:0]      m_in,
    input  wire [255:0]      coins_in,
    output reg  [8*1088-1:0] ct_out,
    output reg               a_fail_o,
    output reg               done
);

  localparam XOF_BLOCKS = 5;
  localparam XOF_BYTES  = 168 * XOF_BLOCKS;

  reg [8*1184-1:0] pk_r;
  reg [255:0]      m_r;
  reg [255:0]      coins_r;

  // ---- unpack pk ----
  reg  fb_start; wire [4095:0] fb0, fb1, fb2; wire fb_done;
  polyvec_frombytes u_fb (.clk(clk), .rst_n(rst_n), .start_i(fb_start),
                          .bytes_in(pk_r[9215:0]), .a0_out(fb0), .a1_out(fb1), .a2_out(fb2),
                          .done(fb_done));

  // ---- message -> polynomial ----
  reg  fm_start; wire [4095:0] fm_out; wire fm_done;
  poly_frommsg u_fm (.clk(clk), .rst_n(rst_n), .start_i(fm_start), .msg_in(m_r),
                     .coeffs_out(fm_out), .done(fm_done));

  // ---- XOF + rejection sampling (matrix A^T) ----
  reg  [8*34-1:0] xof_in; reg xof_start; wire [8*XOF_BYTES-1:0] xof_out; wire xof_done;
  keccak_sponge #(.RATE_BYTES(168), .IN_LEN(34), .OUT_LEN(XOF_BYTES), .PAD_BYTE(8'h1F))
      u_xof (.clk(clk), .rst_n(rst_n), .start_i(xof_start), .in_bytes(xof_in),
             .out_bytes(xof_out), .done(xof_done));
  reg  rej_start; wire [4095:0] rej_out; wire [8:0] rej_ctr; wire rej_done;
  rej_uniform #(.BUFLEN(XOF_BYTES), .LEN(256))
      u_rej (.clk(clk), .rst_n(rst_n), .start_i(rej_start), .buf_in(xof_out),
             .r_out(rej_out), .ctr_out(rej_ctr), .done(rej_done));

  // ---- PRF + CBD (noise) ----
  reg  [8*33-1:0] prf_in; reg prf_start; wire [1023:0] prf_out; wire prf_done;
  keccak_sponge #(.RATE_BYTES(136), .IN_LEN(33), .OUT_LEN(128), .PAD_BYTE(8'h1F))
      u_prf (.clk(clk), .rst_n(rst_n), .start_i(prf_start), .in_bytes(prf_in),
             .out_bytes(prf_out), .done(prf_done));
  reg  cbd_start; wire [4095:0] cbd_out; wire cbd_done;
  poly_cbd_eta2 u_cbd (.clk(clk), .rst_n(rst_n), .start_i(cbd_start),
                       .buf_in(prf_out), .coeffs_out(cbd_out), .done(cbd_done));

  // ---- IND-CPA encrypt arithmetic ----
  reg  [4095:0] AT [0:8];
  reg  [4095:0] N  [0:6];
  reg  [4095:0] pkpv [0:2];
  reg  [4095:0] k_r;
  reg  enc_start; wire enc_done;
  wire [4095:0] spn0, spn1, spn2, b0, b1, b2, v_o;
  indcpa_enc_arith u_enc (
      .clk(clk), .rst_n(rst_n), .start_i(enc_start),
      .at00_in(AT[0]), .at01_in(AT[1]), .at02_in(AT[2]),
      .at10_in(AT[3]), .at11_in(AT[4]), .at12_in(AT[5]),
      .at20_in(AT[6]), .at21_in(AT[7]), .at22_in(AT[8]),
      .pkpv0_in(pkpv[0]), .pkpv1_in(pkpv[1]), .pkpv2_in(pkpv[2]),
      .k_in(k_r),
      .sp0_in(N[0]), .sp1_in(N[1]), .sp2_in(N[2]),
      .ep0_in(N[3]), .ep1_in(N[4]), .ep2_in(N[5]),
      .epp_in(N[6]),
      .sp_ntt0_out(spn0), .sp_ntt1_out(spn1), .sp_ntt2_out(spn2),
      .b0_out(b0), .b1_out(b1), .b2_out(b2), .v_out(v_o), .done(enc_done));

  // ---- ciphertext packing ----
  reg  pvc_start; wire [7679:0] pvc_out; wire pvc_done;
  polyvec_compress u_pvc (.clk(clk), .rst_n(rst_n), .start_i(pvc_start),
                          .a0_in(b0), .a1_in(b1), .a2_in(b2),
                          .bytes_out(pvc_out), .done(pvc_done));
  reg  pc_start; wire [1023:0] pc_out; wire pc_done;
  poly_compress u_pc (.clk(clk), .rst_n(rst_n), .start_i(pc_start),
                      .coeffs_in(v_o), .bytes_out(pc_out), .done(pc_done));

  // ---- control ----
  localparam [5:0]
      S_IDLE   = 6'd0,
      S_FB_GO  = 6'd1,  S_FB_W  = 6'd2,
      S_FM_GO  = 6'd3,  S_FM_W  = 6'd4,
      S_XOF_SET= 6'd5,  S_XOF_GO= 6'd6,  S_XOF_W= 6'd7,
      S_REJ_GO = 6'd8,  S_REJ_W = 6'd9,
      S_PRF_SET= 6'd10, S_PRF_GO= 6'd11, S_PRF_W= 6'd12,
      S_CBD_GO = 6'd13, S_CBD_W = 6'd14,
      S_ENC_GO = 6'd15, S_ENC_W = 6'd16,
      S_PVC_GO = 6'd17, S_PVC_W = 6'd18,
      S_PC_GO  = 6'd19, S_PC_W  = 6'd20,
      S_FIN    = 6'd21;
  reg [5:0]   st;
  reg [3:0]   idx;
  reg [7:0]   mi, mj;
  reg [255:0] seed_r;
  reg [7679:0] pvc_bytes;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; idx <= 0; done <= 1'b0; a_fail_o <= 1'b0;
      fb_start <= 0; fm_start <= 0; xof_start <= 0;
      rej_start <= 0; prf_start <= 0; cbd_start <= 0; enc_start <= 0;
      pvc_start <= 0; pc_start <= 0;
      ct_out <= 0;
    end else begin
      fb_start <= 0; fm_start <= 0; xof_start <= 0;
      rej_start <= 0; prf_start <= 0; cbd_start <= 0; enc_start <= 0;
      pvc_start <= 0; pc_start <= 0;
      done <= 1'b0;
      case (st)
        S_IDLE: if (start_i) begin
          a_fail_o <= 1'b0;
          pk_r <= pk_in; m_r <= m_in; coins_r <= coins_in;
          st <= S_FB_GO;
        end
        S_FB_GO: begin fb_start <= 1; st <= S_FB_W; end
        S_FB_W: if (fb_done) begin
          pkpv[0] <= fb0; pkpv[1] <= fb1; pkpv[2] <= fb2;
          seed_r  <= pk_r[9471:9216];
          st <= S_FM_GO;
        end
        S_FM_GO: begin fm_start <= 1; st <= S_FM_W; end
        S_FM_W: if (fm_done) begin
          k_r <= fm_out;
          idx <= 0; mi <= 8'd0; mj <= 8'd0;
          st  <= S_XOF_SET;
        end
        // AT[i][j]: SHAKE128(seed || i || j)   (gen_at: absorb(seed, i, j))
        S_XOF_SET: begin xof_in <= {mj, mi, seed_r}; st <= S_XOF_GO; end   // byte32=i, byte33=j
        S_XOF_GO:  begin xof_start <= 1; st <= S_XOF_W; end
        S_XOF_W:   if (xof_done) st <= S_REJ_GO;
        S_REJ_GO:  begin rej_start <= 1; st <= S_REJ_W; end
        S_REJ_W: if (rej_done) begin
          AT[idx] <= rej_out;
          if (rej_ctr != 9'd256) a_fail_o <= 1'b1;
          if (idx == 4'd8) begin idx <= 0; st <= S_PRF_SET; end
          else begin
            idx <= idx + 4'd1;
            if (mj == 8'd2) begin mj <= 8'd0; mi <= mi + 8'd1; end
            else mj <= mj + 8'd1;
            st <= S_XOF_SET;
          end
        end
        // noise nonce 0..6 (sp0..2, ep0..2, epp)
        S_PRF_SET: begin prf_in <= {{4'd0, idx}, coins_r}; st <= S_PRF_GO; end
        S_PRF_GO:  begin prf_start <= 1; st <= S_PRF_W; end
        S_PRF_W:   if (prf_done) st <= S_CBD_GO;
        S_CBD_GO:  begin cbd_start <= 1; st <= S_CBD_W; end
        S_CBD_W: if (cbd_done) begin
          N[idx] <= cbd_out;
          if (idx == 4'd6) st <= S_ENC_GO;
          else begin idx <= idx + 4'd1; st <= S_PRF_SET; end
        end
        S_ENC_GO: begin enc_start <= 1; st <= S_ENC_W; end
        S_ENC_W:  if (enc_done) st <= S_PVC_GO;
        S_PVC_GO: begin pvc_start <= 1; st <= S_PVC_W; end
        S_PVC_W:  if (pvc_done) begin pvc_bytes <= pvc_out; st <= S_PC_GO; end
        S_PC_GO:  begin pc_start <= 1; st <= S_PC_W; end
        S_PC_W: if (pc_done) begin
          ct_out <= {pc_out, pvc_bytes};      // 960 B polyvec || 128 B v
          st <= S_FIN;
        end
        S_FIN: begin done <= 1'b1; st <= S_IDLE; end
        default: st <= S_IDLE;
      endcase
    end
  end

endmodule
