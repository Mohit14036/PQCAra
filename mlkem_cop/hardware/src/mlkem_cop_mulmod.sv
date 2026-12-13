// Pipelined modular multiplier: res_o = a_i * b_i mod q, five cycles after the
// operands, one result per cycle. Operands are any 12-bit values; the result is
// always in [0, q).
//
// Barrett reduction: with M = floor(2^28 / q) the estimate qe = (n * M) >> 28 is
// the true quotient or one less for every n < 2^24 (checked exhaustively), so
// n - qe * q is below 2q and one conditional subtraction finishes it. Only the
// low 13 bits are needed for the difference. q = 2^11 + 2^10 + 2^8 + 1, so
// qe * q is a sum of shifts.
//
// The registers have no reset, so they can be placed inside the DSP blocks.

module mlkem_cop_mulmod
  import mlkem_cop_pkg::*;
(
    input  logic  clk_i,
    input  coef_t a_i,
    input  coef_t b_i,
    output coef_t res_o
);
  localparam logic [16:0] M = 17'((32'd1 << 28) / 32'(Q));

  logic [23:0] m_q, p_q;    // product
  logic [40:0] e;           // p * M
  logic [12:0] qe_q;        // quotient estimate, at most 5039
  logic [12:0] n_q, r_q;
  coef_t       res_q;

  assign e = 41'(p_q) * 41'(M);

  always_ff @(posedge clk_i) begin
    m_q   <= 24'(a_i) * 24'(b_i);
    p_q   <= m_q;
    qe_q  <= e[40:28];
    n_q   <= p_q[12:0];
    r_q   <= n_q - (qe_q + {qe_q[4:0], 8'd0} + {qe_q[2:0], 10'd0} + {qe_q[1:0], 11'd0});
    res_q <= (r_q >= 13'(Q)) ? coef_t'(r_q - 13'(Q)) : coef_t'(r_q);
  end

  assign res_o = res_q;
endmodule
