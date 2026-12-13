// Unit testbench of mlkem_cop_poly: the poly unit plus the banked poly memory.
// While the unit is idle the host port (h_*) uses logical port A, so the C++
// driver can load and read back slots between operations; while it runs, the
// unit owns the raw bank ports.
module tb_poly
  import mlkem_cop_pkg::*;
(
    input  logic       clk_i,
    input  logic       rst_ni,
    input  logic       start_i,
    input  logic [2:0] op_i,
    input  slot_t      dst_i,
    input  slot_t      sa_i,
    input  slot_t      sb_i,
    input  logic       acc_i,
    output logic       done_o,
    input  logic       h_en_i,
    input  logic       h_we_i,
    input  mem_addr_t  h_addr_i,
    input  mem_data_t  h_wdata_i,
    output mem_data_t  h_rdata_o
);
  logic busy_q;
  always_ff @(posedge clk_i or negedge rst_ni)
    if (!rst_ni) busy_q <= 1'b0;
    else if (start_i) busy_q <= 1'b1;
    else if (done_o) busy_q <= 1'b0;

  logic       en[2][2], we[2][2];
  bank_addr_t addr[2][2];
  mem_data_t  wdata[2][2], rdata[2][2];

  mlkem_cop_poly i_poly (
      .clk_i, .rst_ni, .start_i, .op_i, .dst_i, .sa_i, .sb_i, .acc_i, .done_o,
      .mem_en_o(en), .mem_we_o(we), .mem_addr_o(addr), .mem_wdata_o(wdata), .mem_rdata_i(rdata));

  mlkem_cop_polymem i_mem (
      .clk_i,
      .a_en_i(h_en_i && !busy_q), .a_we_i(h_we_i), .a_addr_i(h_addr_i), .a_wdata_i(h_wdata_i),
      .a_rdata_o(h_rdata_o),
      .b_en_i(1'b0), .b_we_i(1'b0), .b_addr_i('0), .b_wdata_i('0), .b_rdata_o(),
      .raw_sel_i(busy_q || start_i),
      .raw_en_i(en), .raw_we_i(we), .raw_addr_i(addr), .raw_wdata_i(wdata), .raw_rdata_o(rdata));
endmodule
