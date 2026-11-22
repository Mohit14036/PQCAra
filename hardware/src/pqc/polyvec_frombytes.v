`include "pqc_config.vh"
`timescale 1ns/1ps
// polyvec_frombytes.v -- matches ref/poly.c's poly_frombytes() (called
// 3x by ref/polyvec.c's polyvec_frombytes()) for K=3: inverse of
// polyvec_tobytes.v.
//
//   r[2*i]   = (a[3*i+0] | (a[3*i+1]<<8)) & 0xFFF
//   r[2*i+1] = (a[3*i+1]>>4 | (a[3*i+2]<<4)) & 0xFFF
//
// One group of 3 input bytes (-> 2 coefficients) per cycle, 128 groups
// per polynomial x 3 polynomials = 384 cycles total.

module polyvec_frombytes_serial (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start_i,
    input  wire [9215:0] bytes_in,    // 1152 bytes = 3*384
    output reg  [4095:0] a0_out, a1_out, a2_out,  // K=3 polys, 256 x signed 16-bit each
    output reg            done
);

  reg [7:0] mem [0:1151];
  reg [1:0] poly_idx;
  reg [6:0] grp_r;

  wire [7:0] b0 = mem[384*poly_idx + 3*grp_r + 0];
  wire [7:0] b1 = mem[384*poly_idx + 3*grp_r + 1];
  wire [7:0] b2 = mem[384*poly_idx + 3*grp_r + 2];

  wire [11:0] c0 = {b1[3:0], b0};
  wire [11:0] c1 = {b2, b1[7:4]};

  reg signed [15:0] out_mem [0:255];
  integer li;

  localparam IDLE = 2'd0, RUN = 2'd1, STORE = 2'd2, DONE = 2'd3;
  reg [1:0] state_q, state_d;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q  <= IDLE;
      done     <= 1'b0;
      poly_idx <= 2'd0;
    end else begin
      state_q <= state_d;
      case (state_q)
        IDLE: begin
          done <= 1'b0;
          if (start_i) begin
            for (li = 0; li < 1152; li = li + 1) mem[li] = bytes_in[8*li +: 8];
            poly_idx <= 2'd0;
            grp_r    <= 7'd0;
          end
        end
        RUN: begin
          out_mem[2*grp_r+0] <= $signed({4'b0, c0});
          out_mem[2*grp_r+1] <= $signed({4'b0, c1});
          if (grp_r != 7'd127)
            grp_r <= grp_r + 1;
        end
        STORE: begin
          case (poly_idx)
            2'd0: for (li = 0; li < 256; li = li + 1) a0_out[16*li +: 16] <= out_mem[li];
            2'd1: for (li = 0; li < 256; li = li + 1) a1_out[16*li +: 16] <= out_mem[li];
            2'd2: for (li = 0; li < 256; li = li + 1) a2_out[16*li +: 16] <= out_mem[li];
          endcase
          if (poly_idx != 2'd2) begin
            poly_idx <= poly_idx + 1;
            grp_r    <= 7'd0;
          end
        end
        DONE: begin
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
      RUN:  if (grp_r == 7'd127) state_d = STORE;
      STORE: begin
        if (poly_idx == 2'd2) state_d = DONE;
        else                  state_d = RUN;
      end
      DONE: state_d = IDLE;
      default: state_d = IDLE;
    endcase
  end

endmodule

// ---------------------------------------------------------------------------
// Build option PQC_PACK (pqc_config.vh) selects the implementation:
//   0 : polyvec_frombytes_serial -- the original datapath, one 3-byte group per cycle (384 cycles + per-poly stores).
//   1 : polyvec_frombytes_par    -- every group evaluated in the same cycle by the
//       same per-group function, result registered once (1 cycle).
// Both produce identical outputs; _par trades area for latency.
// ---------------------------------------------------------------------------

module polyvec_frombytes (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start_i,
    input  wire [9215:0] bytes_in,
    output wire [4095:0] a0_out, a1_out, a2_out,
    output wire          done
);
  generate
    if (`PQC_PACK == 0) begin : g_serial
      polyvec_frombytes_serial u_blk (.clk(clk), .rst_n(rst_n), .start_i(start_i), .bytes_in(bytes_in), .a0_out(a0_out), .a1_out(a1_out), .a2_out(a2_out), .done(done));
    end else begin : g_par
      polyvec_frombytes_par u_blk (.clk(clk), .rst_n(rst_n), .start_i(start_i), .bytes_in(bytes_in), .a0_out(a0_out), .a1_out(a1_out), .a2_out(a2_out), .done(done));
    end
  endgenerate
endmodule

module polyvec_frombytes_par (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start_i,
    input  wire [9215:0] bytes_in,
    output reg  [4095:0] a0_out, a1_out, a2_out,
    output reg            done
);
  wire [4095:0] comb [0:2];
  genvar gp, gg;
  generate
    for (gp = 0; gp < 3; gp = gp + 1) begin : g_p
      for (gg = 0; gg < 128; gg = gg + 1) begin : g_g
        wire [7:0] b0 = bytes_in[8*(384*gp + 3*gg + 0) +: 8];
        wire [7:0] b1 = bytes_in[8*(384*gp + 3*gg + 1) +: 8];
        wire [7:0] b2 = bytes_in[8*(384*gp + 3*gg + 2) +: 8];
        assign comb[gp][16*(2*gg+0) +: 16] = {4'b0, b1[3:0], b0};
        assign comb[gp][16*(2*gg+1) +: 16] = {4'b0, b2, b1[7:4]};
      end
    end
  endgenerate
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      done <= 1'b0;
    end else begin
      done <= start_i;
      if (start_i) begin
        a0_out <= comb[0];
        a1_out <= comb[1];
        a2_out <= comb[2];
      end
    end
  end
endmodule
