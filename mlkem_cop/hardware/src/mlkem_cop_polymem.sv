// Polynomial memory of the ML-KEM co-processor.
//
// 32 slots x 128 words x 24 bits (two 12-bit coefficients per word), built as
// two banks: bank 0 holds the even words, bank 1 the odd words. Each bank is a
// true dual-port RAM of 2048 x 24 bits (standard inference template, maps to
// block RAM). Reads are synchronous: data appears the cycle after the request.
//
// Two ways in:
//   Logical ports A and B (LSU, Keccak sampler, PADD/PSUB/PWRC/PRDC): one
//     word each per cycle at any address. Port A always uses port a of the
//     addressed bank and port B port b, so A and B never conflict.
//   Raw bank ports (poly unit, raw_sel_i = 1): both ports of both banks, i.e.
//     two even and two odd words per cycle. This is what lets NTT/INTT and
//     BASEMUL work on two words at a time.

module mlkem_cop_polymem
  import mlkem_cop_pkg::*;
(
    input  logic        clk_i,
    // logical port A
    input  logic        a_en_i,
    input  logic        a_we_i,
    input  mem_addr_t   a_addr_i,
    input  mem_data_t   a_wdata_i,
    output mem_data_t   a_rdata_o,
    // logical port B
    input  logic        b_en_i,
    input  logic        b_we_i,
    input  mem_addr_t   b_addr_i,
    input  mem_data_t   b_wdata_i,
    output mem_data_t   b_rdata_o,
    // raw bank ports, index [bank][port] with port 0 = a, 1 = b
    input  logic        raw_sel_i,
    input  logic        raw_en_i   [2][2],
    input  logic        raw_we_i   [2][2],
    input  bank_addr_t  raw_addr_i [2][2],
    input  mem_data_t   raw_wdata_i[2][2],
    output mem_data_t   raw_rdata_o[2][2]
);

  // Per bank, per port request after the logical/raw selection.
  logic       en   [2][2];
  logic       we   [2][2];
  bank_addr_t addr [2][2];
  mem_data_t  wdata[2][2];
  mem_data_t  rdata[2][2];
  logic       a_bank_q, b_bank_q;  // bank of the last logical read, for the data mux

  always_comb begin
    for (int k = 0; k < 2; k++) begin
      if (raw_sel_i) begin
        for (int p = 0; p < 2; p++) begin
          en[k][p]    = raw_en_i[k][p];
          we[k][p]    = raw_we_i[k][p];
          addr[k][p]  = raw_addr_i[k][p];
          wdata[k][p] = raw_wdata_i[k][p];
        end
      end else begin
        en[k][0]    = a_en_i && (a_addr_i[0] == 1'(k));
        we[k][0]    = a_we_i;
        addr[k][0]  = bank_addr_t'(a_addr_i >> 1);
        wdata[k][0] = a_wdata_i;
        en[k][1]    = b_en_i && (b_addr_i[0] == 1'(k));
        we[k][1]    = b_we_i;
        addr[k][1]  = bank_addr_t'(b_addr_i >> 1);
        wdata[k][1] = b_wdata_i;
      end
    end
  end

  always_ff @(posedge clk_i) begin
    if (a_en_i && !a_we_i) a_bank_q <= a_addr_i[0];
    if (b_en_i && !b_we_i) b_bank_q <= b_addr_i[0];
  end

  assign a_rdata_o   = rdata[a_bank_q][0];
  assign b_rdata_o   = rdata[b_bank_q][1];
  assign raw_rdata_o = rdata;

  for (genvar k = 0; k < 2; k++) begin : gen_bank
    // Both ports may write the array; each address is written by one port at a time.
    /* verilator lint_off MULTIDRIVEN */
    mem_data_t mem[1 << BankAddrW];
    /* verilator lint_on MULTIDRIVEN */
    for (genvar p = 0; p < 2; p++) begin : gen_port
      always_ff @(posedge clk_i) begin
        if (en[k][p]) begin
          if (we[k][p]) mem[addr[k][p]] <= wdata[k][p];
          else rdata[k][p] <= mem[addr[k][p]];
        end
      end
    end
  end

endmodule
