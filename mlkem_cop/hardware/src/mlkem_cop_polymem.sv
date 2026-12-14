// Polynomial memory of the ML-KEM co-processor.
//
// 32 slots x 32 rows x 96 bits: one row is a vector of eight 12-bit
// coefficients. Two banks; row r is in bank ^r at bank address {slot, r[4:1]}
// (see mlkem_cop_pkg). Each bank is a true dual-port RAM of 512 x 96 bits
// (standard inference template, maps to block RAM). Reads are synchronous: data
// appears the cycle after the request.
//
// Two ways in, usable in the same cycle:
//   Raw bank ports (poly unit): both ports of both banks, i.e. up to four rows
//     (32 coefficients) per cycle. They always have priority.
//   Side port S (LSU, Keccak samplers, PZERO/PWRC/PRDC): one row per cycle at
//     any address. It uses whichever port of the addressed bank the poly unit
//     leaves idle in that cycle, which lets PLOAD/PSTORE/GENA/NOISE run while
//     the poly unit works on other slots. s_gnt_o says whether the access can
//     take place this cycle; it depends only on the address and the raw ports,
//     never on s_en_i, so a requester may use it to decide whether to request.
//     Read data appears on s_rdata_o the next cycle, as usual.

module mlkem_cop_polymem
  import mlkem_cop_pkg::*;
(
    input  logic        clk_i,
    // side port
    input  logic        s_en_i,
    input  logic        s_we_i,
    input  mem_addr_t   s_addr_i,
    input  mem_data_t   s_wdata_i,
    output logic        s_gnt_o,
    output mem_data_t   s_rdata_o,
    // raw bank ports, index [bank][port] with port 0 = a, 1 = b
    input  logic        raw_en_i   [2][2],
    input  logic        raw_we_i   [2][2],
    input  bank_addr_t  raw_addr_i [2][2],
    input  mem_data_t   raw_wdata_i[2][2],
    output mem_data_t   raw_rdata_o[2][2]
);

  // Per bank, per port request after merging the side port in.
  logic       en   [2][2];
  logic       we   [2][2];
  bank_addr_t addr [2][2];
  mem_data_t  wdata[2][2];
  mem_data_t  rdata[2][2];

  logic s_bank, s_port;        // bank of the side access and the port it gets
  logic s_bank_q, s_port_q;    // the same for the last side read, for the data mux

  assign s_bank  = row_bank(row_t'(s_addr_i));
  assign s_port  = raw_en_i[s_bank][0];          // port a if idle, else port b
  assign s_gnt_o = !raw_en_i[s_bank][0] || !raw_en_i[s_bank][1];

  always_comb begin
    for (int k = 0; k < 2; k++) begin
      for (int p = 0; p < 2; p++) begin
        en[k][p]    = raw_en_i[k][p];
        we[k][p]    = raw_we_i[k][p];
        addr[k][p]  = raw_addr_i[k][p];
        wdata[k][p] = raw_wdata_i[k][p];
      end
    end
    if (s_en_i && s_gnt_o) begin
      en[s_bank][s_port]    = 1'b1;
      we[s_bank][s_port]    = s_we_i;
      addr[s_bank][s_port]  = bank_addr_t'(s_addr_i >> 1);
      wdata[s_bank][s_port] = s_wdata_i;
    end
  end

  always_ff @(posedge clk_i) begin
    if (s_en_i && s_gnt_o && !s_we_i) begin
      s_bank_q <= s_bank;
      s_port_q <= s_port;
    end
  end

  assign s_rdata_o   = rdata[s_bank_q][s_port_q];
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
