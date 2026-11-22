`include "pqc_config.vh"
// =============================================================
// poly_cbd_eta2.v -- centered binomial distribution sampler, eta=2.
// Matches ref/cbd.c's cbd2(): consumes 128 bytes (2*KYBER_N/4) of
// real PRF output and produces 256 coefficients in {-2,-1,0,1,2}.
//
// One group of 4 input bytes (-> 8 output coefficients) processed
// per cycle, via the same SWAR popcount-of-bit-pairs trick as the
// real C code:
//   t = load32_le(buf[4*i .. 4*i+3])
//   d = (t & 0x55555555) + ((t>>1) & 0x55555555)   // each 2-bit
//       lane of d now holds the popcount (0..2) of the matching
//       2-bit lane of t
//   for j in 0..7: a = d[4j+1:4j], b = d[4j+3:4j+2]; coeff = a - b
// =============================================================

module poly_cbd_eta2_serial (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         start_i,
    input  wire [1023:0] buf_in,     // 128 bytes, little-endian byte order (buf_in[7:0]=byte0, ...)
    output reg  [4095:0] coeffs_out, // 256 x 16-bit signed coefficients
    output reg           done
);

    localparam IDLE = 2'd0, RUN = 2'd1, FINISH = 2'd2;
    reg [1:0] state_r;
    integer i, j;
    reg [31:0] t, d;
    reg signed [15:0] a, b;
    reg [4095:0] coeffs_mem;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_r <= IDLE;
            done    <= 1'b0;
            i       <= 0;
        end else begin
            case (state_r)
                IDLE: begin
                    done <= 1'b0;
                    if (start_i) begin
                        i       <= 0;
                        state_r <= RUN;
                    end
                end

                RUN: begin
                    t = buf_in[32*i +: 32];
                    d = (t & 32'h55555555) + ((t >> 1) & 32'h55555555);
                    for (j = 0; j < 8; j = j + 1) begin
                        a = $signed({14'd0, d[4*j+1 -: 2]});
                        b = $signed({14'd0, d[4*j+3 -: 2]});
                        coeffs_mem[16*(8*i+j) +: 16] <= a - b;
                    end
                    if (i == 31) begin
                        state_r <= FINISH;
                    end else begin
                        i <= i + 1;
                    end
                end

                FINISH: begin
                    coeffs_out <= coeffs_mem;
                    done       <= 1'b1;
                    state_r    <= IDLE;
                end

                default: state_r <= IDLE;
            endcase
        end
    end

endmodule

// ---------------------------------------------------------------------------
// Build option PQC_PACK (pqc_config.vh) selects the implementation:
//   0 : poly_cbd_eta2_serial -- the original datapath, one 32-bit word (8 coefficients) per cycle (32 cycles).
//   1 : poly_cbd_eta2_par    -- every group evaluated in the same cycle by the
//       same per-group function, result registered once (1 cycle).
// Both produce identical outputs; _par trades area for latency.
// ---------------------------------------------------------------------------

module poly_cbd_eta2 (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         start_i,
    input  wire [1023:0] buf_in,
    output wire [4095:0] coeffs_out,
    output wire          done
);
  generate
    if (`PQC_PACK == 0) begin : g_serial
      poly_cbd_eta2_serial u_blk (.clk(clk), .rst_n(rst_n), .start_i(start_i), .buf_in(buf_in), .coeffs_out(coeffs_out), .done(done));
    end else begin : g_par
      poly_cbd_eta2_par u_blk (.clk(clk), .rst_n(rst_n), .start_i(start_i), .buf_in(buf_in), .coeffs_out(coeffs_out), .done(done));
    end
  endgenerate
endmodule

module poly_cbd_eta2_par (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         start_i,
    input  wire [1023:0] buf_in,
    output reg  [4095:0] coeffs_out,
    output reg           done
);
  wire [4095:0] comb;
  genvar gw, gj;
  generate
    for (gw = 0; gw < 32; gw = gw + 1) begin : g_w
      wire [31:0] t = buf_in[32*gw +: 32];
      wire [31:0] d = (t & 32'h55555555) + ((t >> 1) & 32'h55555555);
      for (gj = 0; gj < 8; gj = gj + 1) begin : g_j
        wire signed [15:0] a = $signed({14'd0, d[4*gj+1 -: 2]});
        wire signed [15:0] b = $signed({14'd0, d[4*gj+3 -: 2]});
        assign comb[16*(8*gw+gj) +: 16] = a - b;
      end
    end
  endgenerate
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      done <= 1'b0;
    end else begin
      done <= start_i;
      if (start_i) begin
        coeffs_out <= comb;
      end
    end
  end
endmodule
