// Unit testbench of mlkem_cop_keccak: the Keccak unit, its AXI master connected
// to tb_axi_mem, and its poly memory write port exposed to the C++ driver.
`include "axi/typedef.svh"
module tb_keccak
  import mlkem_cop_pkg::*;
(
    input  logic        clk_i,
    input  logic        rst_ni,
    input  logic        stall_i,
    input  logic        start_i,
    input  logic [2:0]  op_i,
    input  logic [1:0]  mode_i,
    input  logic [63:0] addr_i,
    input  logic [23:0] len_i,
    input  slot_t       slot_i,
    input  logic [7:0]  imm0_i,
    input  logic [7:0]  imm1_i,
    output logic        done_o,
    output logic        err_o,
    output logic        mem_en_o,
    output logic        mem_we_o,
    output mem_addr_t   mem_addr_o,
    output mem_data_t   mem_wdata_o,
    input  logic        mem_gnt_i
);
  `AXI_TYPEDEF_ALL(tb, logic [63:0], logic [3:0], logic [63:0], logic [7:0], logic [0:0])

  tb_req_t  axi_req;
  tb_resp_t axi_resp;

  mlkem_cop_keccak #(.axi_req_t(tb_req_t), .axi_resp_t(tb_resp_t)) i_dut (
      .clk_i, .rst_ni, .start_i, .op_i, .mode_i, .addr_i, .len_i, .slot_i, .imm0_i, .imm1_i,
      .done_o, .err_o, .mem_en_o, .mem_we_o, .mem_addr_o, .mem_wdata_o, .mem_gnt_i,
      .axi_req_o(axi_req), .axi_resp_i(axi_resp));

  tb_axi_mem #(.axi_req_t(tb_req_t), .axi_resp_t(tb_resp_t)) i_mem (
      .clk_i, .rst_ni, .stall_i, .axi_req_i(axi_req), .axi_resp_o(axi_resp));
endmodule
