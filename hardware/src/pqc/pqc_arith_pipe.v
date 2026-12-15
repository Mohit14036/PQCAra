`timescale 1ns/1ps
// pqc_arith_pipe.v -- registered (pipelined) versions of the modular
// arithmetic cells, bit-exact with montgomery_reduce.v / barrett_fixed.v but
// with one multiplier per clock cycle instead of a chain of them.

// fqmul_pipe: r = montgomery_reduce(a * b), result valid 3 cycles after the
// inputs.
//   stage 1: p = a * b
//   stage 2: t = (int16)p * QINV
//   stage 3: r = (p - t * Q) >> 16
module fqmul_pipe (
    input  wire               clk,
    input  wire signed [15:0] a,
    input  wire signed [15:0] b,
    output reg  signed [15:0] r
);
  localparam signed [15:0] QINV = -16'sd3327;
  reg signed [31:0] p, p2;
  reg signed [15:0] t;
  wire signed [31:0] pt = p[15:0] * QINV;
  wire signed [31:0] tq = t * 32'sd3329;
  wire signed [31:0] df = p2 - tq;
  always @(posedge clk) begin
    p  <= a * b;
    t  <= pt[15:0];
    p2 <= p;
    r  <= df[31:16];
  end
endmodule

// barrett_pipe: r = barrett_reduce(a), result valid 3 cycles after the input.
//   stage 1: p = V * a
//   stage 2: q = (p + 2^25) >> 26
//   stage 3: r = a - q * Q
module barrett_pipe (
    input  wire               clk,
    input  wire signed [15:0] a,
    output reg  signed [15:0] r
);
  localparam signed [15:0] V = 16'sd20159;
  reg signed [31:0] p;
  reg signed [15:0] a1, a2, q;
  wire signed [31:0] qs = (p + 32'sd33554432) >>> 26;
  wire signed [31:0] qq = q * 32'sd3329;
  always @(posedge clk) begin
    p  <= V * a;
    a1 <= a;
    q  <= qs[15:0];
    a2 <= a1;
    r  <= a2 - qq[15:0];
  end
endmodule

// delay_pipe: W-bit value delayed by N cycles (N >= 1).
module delay_pipe #(parameter integer W = 16, parameter integer N = 1) (
    input  wire         clk,
    input  wire [W-1:0] d,
    output wire [W-1:0] q
);
  reg [W-1:0] sr [0:N-1];
  integer i;
  always @(posedge clk) begin
    sr[0] <= d;
    for (i = 1; i < N; i = i + 1) sr[i] <= sr[i-1];
  end
  assign q = sr[N-1];
endmodule

// basemul_group_p: the four outputs of one Kyber degree-1 basemul group
// (see basemul_group), pipelined; results are valid 7 cycles after the inputs.
module basemul_group_p (
    input  wire               clk,
    input  wire signed [15:0] a0, a1, a2, a3,
    input  wire signed [15:0] b0, b1, b2, b3,
    input  wire signed [15:0] zeta,
    output reg  signed [15:0] r0, r1, r2, r3
);
  wire signed [15:0] zeta_d;
  delay_pipe #(.W(16), .N(3)) u_zd (.clk(clk), .d(zeta), .q(zeta_d));
  wire signed [15:0] zeta_dn = -zeta_d;

  wire signed [15:0] f_a1b1, f_a0b0, f_a0b1, f_a1b0, f_a3b3, f_a2b2, f_a2b3, f_a3b2;
  fqmul_pipe m0 (.clk(clk), .a(a1), .b(b1), .r(f_a1b1));
  fqmul_pipe m2 (.clk(clk), .a(a0), .b(b0), .r(f_a0b0));
  fqmul_pipe m3 (.clk(clk), .a(a0), .b(b1), .r(f_a0b1));
  fqmul_pipe m4 (.clk(clk), .a(a1), .b(b0), .r(f_a1b0));
  fqmul_pipe m5 (.clk(clk), .a(a3), .b(b3), .r(f_a3b3));
  fqmul_pipe m7 (.clk(clk), .a(a2), .b(b2), .r(f_a2b2));
  fqmul_pipe m8 (.clk(clk), .a(a2), .b(b3), .r(f_a2b3));
  fqmul_pipe m9 (.clk(clk), .a(a3), .b(b2), .r(f_a3b2));

  // second multiplication by zeta (cycles 3..6)
  wire signed [15:0] f_a1b1_z, f_a3b3_z;
  fqmul_pipe m1 (.clk(clk), .a(f_a1b1), .b(zeta_d),  .r(f_a1b1_z));
  fqmul_pipe m6 (.clk(clk), .a(f_a3b3), .b(zeta_dn), .r(f_a3b3_z));

  // align the products that skipped the second multiplication
  wire signed [15:0] f_a0b0_d, f_a2b2_d;
  delay_pipe #(.W(16), .N(3)) u_d0 (.clk(clk), .d(f_a0b0), .q(f_a0b0_d));
  delay_pipe #(.W(16), .N(3)) u_d2 (.clk(clk), .d(f_a2b2), .q(f_a2b2_d));

  reg signed [15:0] s1, s3;           // r1 / r3 sums, ready at cycle 4
  wire signed [15:0] s1_d, s3_d;
  always @(posedge clk) begin
    s1 <= f_a0b1 + f_a1b0;
    s3 <= f_a2b3 + f_a3b2;
    r0 <= f_a1b1_z + f_a0b0_d;
    r2 <= f_a3b3_z + f_a2b2_d;
    r1 <= s1_d;
    r3 <= s3_d;
  end
  delay_pipe #(.W(16), .N(2)) u_s1 (.clk(clk), .d(s1), .q(s1_d));
  delay_pipe #(.W(16), .N(2)) u_s3 (.clk(clk), .d(s3), .q(s3_d));
endmodule
