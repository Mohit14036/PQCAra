`timescale 1ns/1ps
// =============================================================
// kem_encaps_top.v -- complete ML-KEM-768 / Kyber-768 encapsulation:
//   pk (1184 B), m (32 B)  ->  ct (1088 B), ss (32 B)
// Mirrors crypto_kem_enc_derand() from the pq-crystals reference:
//   1. h  = SHA3-256(pk)
//   2. kr = SHA3-512(m || h);  ss = kr[0..31];  coins = kr[32..63]
//   3. ct = indcpa_enc(m, pk, coins)         (kem_indcpa_enc_top.v)
// Byte convention for byte-vector ports: byte i is bits [8*i +: 8].
// =============================================================
module kem_encaps_top (
    input  wire              clk,
    input  wire              rst_n,
    input  wire              start_i,
    input  wire [8*1184-1:0] pk_in,
    input  wire [255:0]      m_in,
    output reg  [8*1088-1:0] ct_out,
    output reg  [255:0]      ss_out,
    output reg               a_fail_o,
    output reg               done
);
  reg [8*1184-1:0] pk_r;
  reg [255:0]      m_r;

  reg  hh_start; wire [255:0] hh_out; wire hh_done;
  keccak_sponge #(.RATE_BYTES(136), .IN_LEN(1184), .OUT_LEN(32), .PAD_BYTE(8'h06))
      u_hh (.clk(clk), .rst_n(rst_n), .start_i(hh_start), .in_bytes(pk_r),
            .out_bytes(hh_out), .done(hh_done));

  reg  [511:0] hg_in; reg hg_start; wire [511:0] hg_out; wire hg_done;
  keccak_sponge #(.RATE_BYTES(72), .IN_LEN(64), .OUT_LEN(64), .PAD_BYTE(8'h06))
      u_hg (.clk(clk), .rst_n(rst_n), .start_i(hg_start), .in_bytes(hg_in),
            .out_bytes(hg_out), .done(hg_done));

  reg  [255:0] coins_r, kk_r;
  reg  ie_start; wire [8*1088-1:0] ie_ct; wire ie_fail, ie_done;
  kem_indcpa_enc_top u_ie (.clk(clk), .rst_n(rst_n), .start_i(ie_start),
                           .pk_in(pk_r), .m_in(m_r), .coins_in(coins_r),
                           .ct_out(ie_ct), .a_fail_o(ie_fail), .done(ie_done));

  localparam [3:0]
      S_IDLE = 4'd0, S_HH_GO = 4'd1, S_HH_W = 4'd2, S_HG_SET = 4'd3,
      S_HG_GO = 4'd4, S_HG_W = 4'd5, S_IE_GO = 4'd6, S_IE_W = 4'd7, S_FIN = 4'd8;
  reg [3:0] st;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; done <= 1'b0; a_fail_o <= 1'b0;
      hh_start <= 0; hg_start <= 0; ie_start <= 0; ct_out <= 0; ss_out <= 0;
    end else begin
      hh_start <= 0; hg_start <= 0; ie_start <= 0; done <= 1'b0;
      case (st)
        S_IDLE: if (start_i) begin
          pk_r <= pk_in; m_r <= m_in; a_fail_o <= 1'b0; st <= S_HH_GO;
        end
        S_HH_GO:  begin hh_start <= 1; st <= S_HH_W; end
        S_HH_W:   if (hh_done) st <= S_HG_SET;
        S_HG_SET: begin hg_in <= {hh_out, m_r}; st <= S_HG_GO; end   // m || H(pk)
        S_HG_GO:  begin hg_start <= 1; st <= S_HG_W; end
        S_HG_W: if (hg_done) begin
          kk_r <= hg_out[255:0]; coins_r <= hg_out[511:256]; st <= S_IE_GO;
        end
        S_IE_GO:  begin ie_start <= 1; st <= S_IE_W; end
        S_IE_W: if (ie_done) begin
          ct_out <= ie_ct; ss_out <= kk_r; a_fail_o <= ie_fail; st <= S_FIN;
        end
        S_FIN: begin done <= 1'b1; st <= S_IDLE; end
        default: st <= S_IDLE;
      endcase
    end
  end
endmodule
