`timescale 1ns/1ps
// poly_tobytes.v -- matches ref/poly.c's poly_tobytes() EXACTLY:
// full-precision (uncompressed, 12-bit/coefficient) serialization used
// for the actual public-key and secret-key wire format (NOT the lossy
// ciphertext compression used by poly_compress.v).
//
//   for(i=0;i<128;i++) {
//     t0 = a->coeffs[2*i];   t0 += (t0>>15) & KYBER_Q;   // positive rep
//     t1 = a->coeffs[2*i+1]; t1 += (t1>>15) & KYBER_Q;
//     r[3*i+0] = t0 >> 0;
//     r[3*i+1] = (t0>>8) | (t1<<4);
//     r[3*i+2] = t1 >> 4;
//   }
//
// One group of 2 coefficients (3 output bytes) per cycle, 128 cycles.

module poly_tobytes (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start_i,
    input  wire [4095:0] coeffs_in,   // 256 x signed 16-bit
    output reg  [3071:0] bytes_out,   // 384 bytes
    output reg            done
);

  localparam KYBER_Q = 16'sd3329;

  reg signed [15:0] mem [0:255];
  reg [6:0] grp_r; // 0..127

  function automatic [11:0] posrep;
    input signed [15:0] u_in;
    reg [15:0] t;
    begin
      t = u_in[15] ? (u_in + KYBER_Q) : u_in;
      posrep = t[11:0];
    end
  endfunction

  wire [11:0] t0 = posrep(mem[2*grp_r+0]);
  wire [11:0] t1 = posrep(mem[2*grp_r+1]);

  reg [7:0] out_mem [0:383];
  integer li;

  localparam IDLE = 2'd0, RUN = 2'd1, DONE = 2'd2;
  reg [1:0] state_q, state_d;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q <= IDLE;
      done    <= 1'b0;
    end else begin
      state_q <= state_d;
      case (state_q)
        IDLE: begin
          done <= 1'b0;
          if (start_i) begin
            for (li = 0; li < 256; li = li + 1) mem[li] = coeffs_in[16*li +: 16];
            grp_r <= 7'd0;
          end
        end
        RUN: begin
          out_mem[3*grp_r+0] <= t0[7:0];
          out_mem[3*grp_r+1] <= {t1[3:0], t0[11:8]};
          out_mem[3*grp_r+2] <= t1[11:4];
          grp_r <= grp_r + 1;
        end
        DONE: begin
          for (li = 0; li < 384; li = li + 1) bytes_out[8*li +: 8] <= out_mem[li];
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
      RUN:  if (grp_r == 7'd127) state_d = DONE;
      DONE: state_d = IDLE;
      default: state_d = IDLE;
    endcase
  end

endmodule
