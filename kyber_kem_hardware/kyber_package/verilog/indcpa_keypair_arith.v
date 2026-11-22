`timescale 1ns/1ps
// indcpa_keypair_arith.v -- orchestrates the ARITHMETIC pipeline of
// ref/indcpa.c's indcpa_keypair_derand() EXACTLY, chaining the
// already-independently-verified building blocks:
//
//   polyvec_ntt(&skpv); polyvec_ntt(&e);          -- via ntt_fwd.v x6
//   for(i=0;i<KYBER_K;i++) {
//     polyvec_basemul_acc_montgomery(&pkpv[i], &a[i], &skpv);  -- via polyvec_basemul_acc.v
//     poly_tomont(&pkpv[i]);                       -- via poly_tomont.v
//   }
//   polyvec_add(&pkpv, &pkpv, &e);                 -- via poly_add.v
//   polyvec_reduce(&pkpv);                         -- via poly_barrett_pass.v
//
// Matrix generation (rej_uniform.v, task #7) and noise sampling (CBD,
// task #1-5) are already independently verified against real data and
// are NOT re-run here; this module takes the real, already-sampled
// matrix a[3][3] and pre-NTT noise polynomials skpv/e as inputs (the
// exact values a real indcpa_keypair_derand() call produces at that
// point in its control flow) and orchestrates everything from there
// through to the final public-key polyvec pkpv, reusing ONE shared
// instance of each already-verified sub-block (not parallel copies),
// driven by this top-level FSM -- the real hardware resource-sharing
// pattern used throughout this project.

module indcpa_keypair_arith (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start_i,
    input  wire [4095:0] a00_in, a01_in, a02_in,   // matrix row 0 (a[0].vec[0..2])
    input  wire [4095:0] a10_in, a11_in, a12_in,   // matrix row 1
    input  wire [4095:0] a20_in, a21_in, a22_in,   // matrix row 2
    input  wire [4095:0] skpv0_in, skpv1_in, skpv2_in,  // pre-NTT secret vector
    input  wire [4095:0] e0_in, e1_in, e2_in,           // pre-NTT error vector
    output reg  [4095:0] skpv_ntt0_out, skpv_ntt1_out, skpv_ntt2_out, // checkpoint
    output reg  [4095:0] e_ntt0_out, e_ntt1_out, e_ntt2_out,           // checkpoint
    output reg  [4095:0] pkpv0_out, pkpv1_out, pkpv2_out,
    output reg            done
);

  // ---- shared sub-block instances, muxed inputs ----
  reg  [4095:0] ntt_in;
  reg           ntt_start;
  wire [4095:0] ntt_out;
  wire          ntt_done;
  ntt_fwd u_ntt (.clk(clk), .rst_n(rst_n), .start_i(ntt_start),
                 .coeffs_in(ntt_in), .coeffs_out(ntt_out), .done(ntt_done));

  reg  [4095:0] bm_a0, bm_a1, bm_a2, bm_b0, bm_b1, bm_b2;
  reg           bm_start;
  wire [4095:0] bm_out;
  wire          bm_done;
  polyvec_basemul_acc u_bm (.clk(clk), .rst_n(rst_n), .start_i(bm_start),
                             .a0_in(bm_a0), .a1_in(bm_a1), .a2_in(bm_a2),
                             .b0_in(bm_b0), .b1_in(bm_b1), .b2_in(bm_b2),
                             .r_out(bm_out), .done(bm_done));

  reg  [4095:0] tm_in;
  reg           tm_start;
  wire [4095:0] tm_out;
  wire          tm_done;
  poly_tomont u_tm (.clk(clk), .rst_n(rst_n), .start_i(tm_start),
                     .coeffs_in(tm_in), .coeffs_out(tm_out), .done(tm_done));

  reg  [4095:0] add_a, add_b;
  reg           add_start;
  wire [4095:0] add_out;
  wire          add_done;
  poly_add u_add (.clk(clk), .rst_n(rst_n), .start_i(add_start),
                   .a_in(add_a), .b_in(add_b), .coeffs_out(add_out), .done(add_done));

  reg  [4095:0] bp_in;
  reg           bp_start;
  wire [4095:0] bp_out;
  wire          bp_done;
  poly_barrett_pass u_bp (.clk(clk), .rst_n(rst_n), .start_i(bp_start),
                           .coeffs_in(bp_in), .coeffs_out(bp_out), .done(bp_done));

  // ---- local storage ----
  reg [4095:0] skpv_ntt_r [0:2];
  reg [4095:0] e_ntt_r    [0:2];
  reg [4095:0] a_mem      [0:2][0:2];
  reg [4095:0] raw_r      [0:2];
  reg [4095:0] tm_r       [0:2];
  reg [4095:0] pkpv_r     [0:2];
  reg [4095:0] ntt_raw_r;      // holds ntt_fwd's raw output pending poly_reduce
  reg [1:0] idx;

  typedef enum logic [4:0] {
    IDLE,
    NTT_SK_GO, NTT_SK_WAIT,
    NTT_E_GO,  NTT_E_WAIT,
    BM_GO, BM_WAIT,
    NTT_SK_BR_GO, NTT_SK_BR_WAIT,
    NTT_E_BR_GO,  NTT_E_BR_WAIT,
    TM_GO, TM_WAIT,
    ADD_GO, ADD_WAIT,
    BP_GO, BP_WAIT,
    NEXT_ROW,
    FINISH
  } state_e;
  state_e state_q, state_d;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q <= IDLE;
      done    <= 1'b0;
      idx     <= 2'd0;
      ntt_start <= 1'b0; bm_start <= 1'b0; tm_start <= 1'b0;
      add_start <= 1'b0; bp_start <= 1'b0;
    end else begin
      state_q <= state_d;
      ntt_start <= 1'b0; bm_start <= 1'b0; tm_start <= 1'b0;
      add_start <= 1'b0; bp_start <= 1'b0;

      case (state_q)
        IDLE: begin
          done <= 1'b0;
          if (start_i) begin
            a_mem[0][0] <= a00_in; a_mem[0][1] <= a01_in; a_mem[0][2] <= a02_in;
            a_mem[1][0] <= a10_in; a_mem[1][1] <= a11_in; a_mem[1][2] <= a12_in;
            a_mem[2][0] <= a20_in; a_mem[2][1] <= a21_in; a_mem[2][2] <= a22_in;
            idx <= 2'd0;
          end
        end

        // ---- stage 1: NTT the 3 secret polys, then poly_reduce each
        // (poly_ntt() = ntt() + poly_reduce(), NOT just ntt() alone --
        // caught by re-running the real reference on captured pre-NTT
        // data and finding it only matched the captured post-NTT data
        // after ALSO applying barrett_reduce to every coefficient) ----
        NTT_SK_GO: begin
          ntt_in <= (idx == 0) ? skpv0_in : (idx == 1) ? skpv1_in : skpv2_in;
          ntt_start <= 1'b1;
        end
        NTT_SK_WAIT: if (ntt_done) ntt_raw_r <= ntt_out;
        NTT_SK_BR_GO: begin
          bp_in <= ntt_raw_r;
          bp_start <= 1'b1;
        end
        NTT_SK_BR_WAIT: begin
          if (bp_done) begin
            skpv_ntt_r[idx] <= bp_out;
            if (idx == 2'd2) idx <= 2'd0;
            else             idx <= idx + 1;
          end
        end

        // ---- stage 2: NTT the 3 error polys, then poly_reduce each ----
        NTT_E_GO: begin
          ntt_in <= (idx == 0) ? e0_in : (idx == 1) ? e1_in : e2_in;
          ntt_start <= 1'b1;
        end
        NTT_E_WAIT: if (ntt_done) ntt_raw_r <= ntt_out;
        NTT_E_BR_GO: begin
          bp_in <= ntt_raw_r;
          bp_start <= 1'b1;
        end
        NTT_E_BR_WAIT: begin
          if (bp_done) begin
            e_ntt_r[idx] <= bp_out;
            if (idx == 2'd2) idx <= 2'd0;
            else             idx <= idx + 1;
          end
        end

        // ---- stage 3: matrix-vector basemul, one row per idx ----
        BM_GO: begin
          bm_a0 <= a_mem[idx][0]; bm_a1 <= a_mem[idx][1]; bm_a2 <= a_mem[idx][2];
          bm_b0 <= skpv_ntt_r[0]; bm_b1 <= skpv_ntt_r[1]; bm_b2 <= skpv_ntt_r[2];
          bm_start <= 1'b1;
        end
        BM_WAIT: if (bm_done) raw_r[idx] <= bm_out;

        // ---- stage 4: poly_tomont on that row's result ----
        TM_GO: begin
          tm_in <= raw_r[idx];
          tm_start <= 1'b1;
        end
        TM_WAIT: if (tm_done) tm_r[idx] <= tm_out;

        // ---- stage 5: add e_ntt[idx] ----
        ADD_GO: begin
          add_a <= tm_r[idx];
          add_b <= e_ntt_r[idx];
          add_start <= 1'b1;
        end
        ADD_WAIT: ; // result consumed directly into BP_GO

        // ---- stage 6: barrett-reduce -> pkpv[idx] ----
        BP_GO: begin
          bp_in <= add_out;
          bp_start <= 1'b1;
        end
        BP_WAIT: if (bp_done) pkpv_r[idx] <= bp_out;

        NEXT_ROW: begin
          if (idx == 2'd2) idx <= 2'd0;
          else             idx <= idx + 1;
        end

        FINISH: begin
          skpv_ntt0_out <= skpv_ntt_r[0]; skpv_ntt1_out <= skpv_ntt_r[1]; skpv_ntt2_out <= skpv_ntt_r[2];
          e_ntt0_out    <= e_ntt_r[0];    e_ntt1_out    <= e_ntt_r[1];    e_ntt2_out    <= e_ntt_r[2];
          pkpv0_out     <= pkpv_r[0];     pkpv1_out     <= pkpv_r[1];     pkpv2_out     <= pkpv_r[2];
          done <= 1'b1;
        end
        default: ;
      endcase
    end
  end

  always @(*) begin
    state_d = state_q;
    case (state_q)
      IDLE:        if (start_i) state_d = NTT_SK_GO;

      NTT_SK_GO:      state_d = NTT_SK_WAIT;
      NTT_SK_WAIT:    if (ntt_done) state_d = NTT_SK_BR_GO;
      NTT_SK_BR_GO:   state_d = NTT_SK_BR_WAIT;
      NTT_SK_BR_WAIT: if (bp_done) begin
                        if (idx == 2'd2) state_d = NTT_E_GO;
                        else              state_d = NTT_SK_GO;
                      end

      NTT_E_GO:      state_d = NTT_E_WAIT;
      NTT_E_WAIT:    if (ntt_done) state_d = NTT_E_BR_GO;
      NTT_E_BR_GO:   state_d = NTT_E_BR_WAIT;
      NTT_E_BR_WAIT: if (bp_done) begin
                       if (idx == 2'd2) state_d = BM_GO;
                       else              state_d = NTT_E_GO;
                     end

      BM_GO:       state_d = BM_WAIT;
      BM_WAIT:     if (bm_done) state_d = TM_GO;

      TM_GO:       state_d = TM_WAIT;
      TM_WAIT:     if (tm_done) state_d = ADD_GO;

      ADD_GO:      state_d = ADD_WAIT;
      ADD_WAIT:    if (add_done) state_d = BP_GO;

      BP_GO:       state_d = BP_WAIT;
      BP_WAIT:     if (bp_done) state_d = NEXT_ROW;

      NEXT_ROW:    if (idx == 2'd2) state_d = FINISH;
                   else              state_d = BM_GO;

      FINISH:      state_d = IDLE;
      default:     state_d = IDLE;
    endcase
  end

endmodule
