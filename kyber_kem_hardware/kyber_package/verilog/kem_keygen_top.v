`timescale 1ns/1ps
// =============================================================
// kem_keygen_top.v -- complete ML-KEM-768 / Kyber-768 key generation:
//   coins (d || z, 64 bytes)  ->  pk (1184 B), sk (2400 B)
// Mirrors crypto_kem_keypair_derand() + indcpa_keypair_derand() from the
// pq-crystals reference step by step, chaining ONLY already-verified
// blocks, sequenced by one FSM that shares a single instance of each:
//
//   1. (rho || sigma) = SHA3-512(d || K)                     keccak_sponge
//   2. for i,j in 0..2: A[i][j] = rej_uniform(SHAKE128(rho||j||i))
//   3. for n in 0..5:  noise[n] = CBD2(SHAKE256(sigma||n))   (s = 0..2, e = 3..5)
//   4. pkpv = A.NTT(s) + NTT(e)                              indcpa_keypair_arith
//   5. pk = polyvec_tobytes(pkpv) || rho
//   6. sk = polyvec_tobytes(NTT(s)) || pk || SHA3-256(pk) || z
//
// Byte convention for all byte-vector ports: byte i is bits [8*i +: 8].
//
// Matrix sampling note: the C reference squeezes 3 SHAKE128 blocks and then
// squeezes single extra blocks only if fewer than 256 coefficients were
// accepted. Rejection sampling over a stream is prefix-consistent (168 is a
// multiple of 3, so no sample straddles a block boundary), so squeezing a
// longer fixed window (XOF_BLOCKS = 5, 840 bytes) yields the identical
// first 256 accepted coefficients. P(fewer than 256 accepted in 840 bytes)
// is ~1e-90; if it ever happened a_fail_o is raised rather than silently
// returning a wrong matrix.
// =============================================================
module kem_keygen_top (
    input  wire              clk,
    input  wire              rst_n,
    input  wire              start_i,
    input  wire [255:0]      d_in,        // coins[0..31]
    input  wire [255:0]      z_in,        // coins[32..63]
    output reg  [8*1184-1:0] pk_out,
    output reg  [8*2400-1:0] sk_out,
    output reg               a_fail_o,    // sticky: rejection sampling ran out of bytes
    output reg               done
);

  localparam XOF_BLOCKS = 5;
  localparam XOF_BYTES  = 168 * XOF_BLOCKS;   // 840

  // ---------------- shared sub-blocks ----------------
  // hash_g : SHA3-512(d || K) -> 64 B
  reg  [8*33-1:0] hg_in;  reg hg_start; wire [511:0] hg_out; wire hg_done;
  keccak_sponge #(.RATE_BYTES(72), .IN_LEN(33), .OUT_LEN(64), .PAD_BYTE(8'h06))
      u_hg (.clk(clk), .rst_n(rst_n), .start_i(hg_start), .in_bytes(hg_in),
            .out_bytes(hg_out), .done(hg_done));

  // xof : SHAKE128(rho || x || y) -> XOF_BYTES
  reg  [8*34-1:0] xof_in; reg xof_start; wire [8*XOF_BYTES-1:0] xof_out; wire xof_done;
  keccak_sponge #(.RATE_BYTES(168), .IN_LEN(34), .OUT_LEN(XOF_BYTES), .PAD_BYTE(8'h1F))
      u_xof (.clk(clk), .rst_n(rst_n), .start_i(xof_start), .in_bytes(xof_in),
             .out_bytes(xof_out), .done(xof_done));

  reg  rej_start; wire [4095:0] rej_out; wire [8:0] rej_ctr; wire rej_done;
  rej_uniform #(.BUFLEN(XOF_BYTES), .LEN(256))
      u_rej (.clk(clk), .rst_n(rst_n), .start_i(rej_start), .buf_in(xof_out),
             .r_out(rej_out), .ctr_out(rej_ctr), .done(rej_done));

  // prf : SHAKE256(sigma || nonce) -> 128 B
  reg  [8*33-1:0] prf_in; reg prf_start; wire [1023:0] prf_out; wire prf_done;
  keccak_sponge #(.RATE_BYTES(136), .IN_LEN(33), .OUT_LEN(128), .PAD_BYTE(8'h1F))
      u_prf (.clk(clk), .rst_n(rst_n), .start_i(prf_start), .in_bytes(prf_in),
             .out_bytes(prf_out), .done(prf_done));

  reg  cbd_start; wire [4095:0] cbd_out; wire cbd_done;
  poly_cbd_eta2 u_cbd (.clk(clk), .rst_n(rst_n), .start_i(cbd_start),
                       .buf_in(prf_out), .coeffs_out(cbd_out), .done(cbd_done));

  // IND-CPA arithmetic core
  reg  kp_start; wire kp_done;
  wire [4095:0] skn0, skn1, skn2, en0, en1, en2, pkv0, pkv1, pkv2;
  reg  [4095:0] A [0:8];
  reg  [4095:0] N [0:5];
  indcpa_keypair_arith u_kp (
      .clk(clk), .rst_n(rst_n), .start_i(kp_start),
      .a00_in(A[0]), .a01_in(A[1]), .a02_in(A[2]),
      .a10_in(A[3]), .a11_in(A[4]), .a12_in(A[5]),
      .a20_in(A[6]), .a21_in(A[7]), .a22_in(A[8]),
      .skpv0_in(N[0]), .skpv1_in(N[1]), .skpv2_in(N[2]),
      .e0_in(N[3]), .e1_in(N[4]), .e2_in(N[5]),
      .skpv_ntt0_out(skn0), .skpv_ntt1_out(skn1), .skpv_ntt2_out(skn2),
      .e_ntt0_out(en0), .e_ntt1_out(en1), .e_ntt2_out(en2),
      .pkpv0_out(pkv0), .pkpv1_out(pkv1), .pkpv2_out(pkv2), .done(kp_done));

  // packing (shared): first NTT(s), then pkpv
  reg  [4095:0] tb_a0, tb_a1, tb_a2; reg tb_start; wire [9215:0] tb_out; wire tb_done;
  polyvec_tobytes u_tb (.clk(clk), .rst_n(rst_n), .start_i(tb_start),
                        .a0_in(tb_a0), .a1_in(tb_a1), .a2_in(tb_a2),
                        .bytes_out(tb_out), .done(tb_done));

  // hash_h : SHA3-256(pk) -> 32 B
  reg  hh_start; wire [255:0] hh_out; wire hh_done;
  keccak_sponge #(.RATE_BYTES(136), .IN_LEN(1184), .OUT_LEN(32), .PAD_BYTE(8'h06))
      u_hh (.clk(clk), .rst_n(rst_n), .start_i(hh_start), .in_bytes(pk_out),
            .out_bytes(hh_out), .done(hh_done));

  // ---------------- control ----------------
  // Uniform pattern per sub-block call: *_SET registers its input, *_GO
  // pulses start for one cycle, *_W waits for the block's done pulse. Inputs
  // are held stable from SET through done (keccak_sponge reads in_bytes
  // across several cycles, so they must not change mid-call).
  localparam [4:0]
      S_IDLE   = 5'd0,
      S_HG_GO  = 5'd1,  S_HG_W  = 5'd2,
      S_XOF_SET= 5'd3,  S_XOF_GO= 5'd4,  S_XOF_W = 5'd5,
      S_REJ_GO = 5'd6,  S_REJ_W = 5'd7,
      S_PRF_SET= 5'd8,  S_PRF_GO= 5'd9,  S_PRF_W = 5'd10,
      S_CBD_GO = 5'd11, S_CBD_W = 5'd12,
      S_KP_GO  = 5'd13, S_KP_W  = 5'd14,
      S_TS_GO  = 5'd15, S_TS_W  = 5'd16,   // tobytes(NTT(s))
      S_TP_GO  = 5'd17, S_TP_W  = 5'd18,   // tobytes(pkpv)
      S_HH_GO  = 5'd19, S_HH_W  = 5'd20,
      S_FIN    = 5'd21;
  reg [4:0]   st;
  reg [3:0]   idx;           // matrix index 0..8, then noise nonce 0..5
  reg [7:0]   mi, mj;        // matrix row/col for the current XOF seed
  reg [255:0] rho, sigma, z_r;
  reg [9215:0] skbytes;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; idx <= 0; done <= 1'b0; a_fail_o <= 1'b0;
      hg_start <= 0; xof_start <= 0; rej_start <= 0; prf_start <= 0;
      cbd_start <= 0; kp_start <= 0; tb_start <= 0; hh_start <= 0;
      pk_out <= 0; sk_out <= 0;
    end else begin
      hg_start <= 0; xof_start <= 0; rej_start <= 0; prf_start <= 0;
      cbd_start <= 0; kp_start <= 0; tb_start <= 0; hh_start <= 0;
      done <= 1'b0;
      case (st)
        S_IDLE: if (start_i) begin
          a_fail_o <= 1'b0;
          z_r   <= z_in;
          hg_in <= {8'd3, d_in};                 // byte 32 = KYBER_K
          st    <= S_HG_GO;
        end
        // (rho, sigma) = SHA3-512(d || K)
        S_HG_GO: begin hg_start <= 1; st <= S_HG_W; end
        S_HG_W: if (hg_done) begin
          rho <= hg_out[255:0]; sigma <= hg_out[511:256];
          idx <= 0; mi <= 8'd0; mj <= 8'd0;
          st  <= S_XOF_SET;
        end
        // matrix A[i][j] = rej_uniform(SHAKE128(rho || j || i))
        S_XOF_SET: begin xof_in <= {mi, mj, rho}; st <= S_XOF_GO; end   // byte32=j, byte33=i
        S_XOF_GO:  begin xof_start <= 1; st <= S_XOF_W; end
        S_XOF_W: if (xof_done) st <= S_REJ_GO;
        S_REJ_GO:  begin rej_start <= 1; st <= S_REJ_W; end
        S_REJ_W: if (rej_done) begin
          A[idx] <= rej_out;
          if (rej_ctr != 9'd256) a_fail_o <= 1'b1;
          if (idx == 4'd8) begin
            idx <= 0; st <= S_PRF_SET;
          end else begin
            idx <= idx + 4'd1;
            if (mj == 8'd2) begin mj <= 8'd0; mi <= mi + 8'd1; end
            else mj <= mj + 8'd1;
            st <= S_XOF_SET;
          end
        end
        // noise n: SHAKE256(sigma || n) -> CBD2; n=0..2 -> s, n=3..5 -> e
        S_PRF_SET: begin prf_in <= {{4'd0, idx}, sigma}; st <= S_PRF_GO; end
        S_PRF_GO:  begin prf_start <= 1; st <= S_PRF_W; end
        S_PRF_W: if (prf_done) st <= S_CBD_GO;
        S_CBD_GO:  begin cbd_start <= 1; st <= S_CBD_W; end
        S_CBD_W: if (cbd_done) begin
          N[idx] <= cbd_out;
          if (idx == 4'd5) st <= S_KP_GO;
          else begin idx <= idx + 4'd1; st <= S_PRF_SET; end
        end
        // pkpv = A.NTT(s) + NTT(e)
        S_KP_GO: begin kp_start <= 1; st <= S_KP_W; end
        S_KP_W: if (kp_done) begin
          tb_a0 <= skn0; tb_a1 <= skn1; tb_a2 <= skn2;
          st <= S_TS_GO;
        end
        S_TS_GO: begin tb_start <= 1; st <= S_TS_W; end
        S_TS_W: if (tb_done) begin
          skbytes <= tb_out;
          tb_a0 <= pkv0; tb_a1 <= pkv1; tb_a2 <= pkv2;
          st <= S_TP_GO;
        end
        S_TP_GO: begin tb_start <= 1; st <= S_TP_W; end
        S_TP_W: if (tb_done) begin
          pk_out <= {rho, tb_out};               // bytes 0..1151 polyvec, 1152..1183 rho
          st <= S_HH_GO;
        end
        S_HH_GO: begin hh_start <= 1; st <= S_HH_W; end
        S_HH_W: if (hh_done) begin
          sk_out <= {z_r, hh_out, pk_out, skbytes};
          st <= S_FIN;
        end
        S_FIN: begin done <= 1'b1; st <= S_IDLE; end
        default: st <= S_IDLE;
      endcase
    end
  end

endmodule
