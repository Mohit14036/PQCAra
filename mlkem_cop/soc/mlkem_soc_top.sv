// ML-KEM SoC: CVA6 (ariane, configuration mlkem_cv64a6) with the ML-KEM
// co-processor, on-chip main memory and a UART, i.e. the whole system needed
// to run the ML-KEM software (sw/apps, linked at 0x8000_0000) without any
// external memory.
//
//   CVA6 data/instruction AXI ──┐                 ┌── memory  0x8000_0000, MemBytes (BRAM)
//                               ├── axi_xbar ─────┤
//   co-processor AXI master  ───┘   2 x 2         └── UART    0x1000_0000, 4 KiB
//
// The crossbar has the configuration of the CVA6 test harness (one transaction
// in flight per port, no added latency) and the memory has the harness SRAM's
// one-cycle latency behind axi2mem, so the cycle counts are those of the CVA6
// test harness in Verilator. There is no boot ROM, debug module or interrupt
// controller: CVA6 starts at the memory base, where the program image
// (InitFile) is preloaded, and the ML-KEM programs use none of them.
//
// Instance names follow the test harness (i_ariane, i_axi_xbar, i_axi2mem)
// so that its switching activity files match this netlist as far as possible.

`include "axi/assign.svh"

module mlkem_soc_top #(
    parameter int unsigned MemBytes   = 256 * 1024,
    parameter string       InitFile   = "",
    parameter int unsigned UartDiv    = 217,
    parameter logic [63:0] TohostAddr = 64'h8000_1000   // simulation only: end of test
) (
    input  logic clk_i,
    input  logic rst_ni,
    output logic uart_tx_o
);
  localparam config_pkg::cva6_cfg_t CVA6Cfg = build_config_pkg::build_config(cva6_config_pkg::cva6_cfg);
  localparam int unsigned AxiAddrW = 64;
  localparam int unsigned AxiDataW = 64;
  localparam int unsigned AxiUserW = CVA6Cfg.AxiUserWidth;
  localparam int unsigned NrMst    = 2;   // crossbar inputs: CVA6, co-processor
  localparam int unsigned NrSlv    = 2;   // crossbar outputs: memory, UART
  localparam int unsigned IdW      = ariane_axi_soc::IdWidth;
  localparam int unsigned IdWSlv   = IdW + $clog2(NrMst);
  localparam int unsigned MemWords = MemBytes / 8;
  localparam logic [63:0] MemBase  = 64'h8000_0000;
  localparam logic [63:0] UartBase = 64'h1000_0000;

  // Reset: synchronised release, as rstgen in the test harness.
  logic rst_n;
  rstgen i_rstgen_main (
      .clk_i      (clk_i),
      .rst_ni     (rst_ni),
      .test_mode_i(1'b0),
      .rst_no     (rst_n),
      .init_no    ()
  );

  // ---------------------------------------------------------------- core
  ariane_axi::req_t  axi_ariane_req, axi_cop_req;
  ariane_axi::resp_t axi_ariane_resp, axi_cop_resp;

  ariane #(
      .CVA6Cfg   (CVA6Cfg),
      .noc_req_t (ariane_axi::req_t),
      .noc_resp_t(ariane_axi::resp_t)
  ) i_ariane (
      .clk_i        (clk_i),
      .rst_ni       (rst_n),
      .boot_addr_i  (CVA6Cfg.VLEN'(MemBase)),
      .hart_id_i    ('0),
      .irq_i        ('0),
      .ipi_i        (1'b0),
      .time_irq_i   (1'b0),
      .debug_req_i  (1'b0),
      .rvfi_probes_o(),
      .noc_req_o    (axi_ariane_req),
      .noc_resp_i   (axi_ariane_resp),
      .cop_req_o    (axi_cop_req),
      .cop_resp_i   (axi_cop_resp)
  );

  // ---------------------------------------------------------------- crossbar
  AXI_BUS #(
      .AXI_ADDR_WIDTH(AxiAddrW),
      .AXI_DATA_WIDTH(AxiDataW),
      .AXI_ID_WIDTH  (IdW),
      .AXI_USER_WIDTH(AxiUserW)
  ) slave[NrMst-1:0] ();

  AXI_BUS #(
      .AXI_ADDR_WIDTH(AxiAddrW),
      .AXI_DATA_WIDTH(AxiDataW),
      .AXI_ID_WIDTH  (IdWSlv),
      .AXI_USER_WIDTH(AxiUserW)
  ) master[NrSlv-1:0] ();

  `AXI_ASSIGN_FROM_REQ(slave[0], axi_ariane_req)
  `AXI_ASSIGN_TO_RESP(axi_ariane_resp, slave[0])
  `AXI_ASSIGN_FROM_REQ(slave[1], axi_cop_req)
  `AXI_ASSIGN_TO_RESP(axi_cop_resp, slave[1])

  axi_pkg::xbar_rule_64_t [NrSlv-1:0] addr_map;
  assign addr_map = '{
      '{idx: 32'd1, start_addr: UartBase, end_addr: UartBase + 64'h1000},
      '{idx: 32'd0, start_addr: MemBase,  end_addr: MemBase + 64'(MemBytes)}
  };

  localparam axi_pkg::xbar_cfg_t XbarCfg = '{
      NoSlvPorts:         NrMst,
      NoMstPorts:         NrSlv,
      MaxMstTrans:        1,
      MaxSlvTrans:        1,
      FallThrough:        1'b0,
      LatencyMode:        axi_pkg::NO_LATENCY,
      AxiIdWidthSlvPorts: IdW,
      AxiIdUsedSlvPorts:  IdW,
      UniqueIds:          1'b0,
      AxiAddrWidth:       AxiAddrW,
      AxiDataWidth:       AxiDataW,
      NoAddrRules:        NrSlv
  };

  axi_xbar_intf #(
      .AXI_USER_WIDTH(AxiUserW),
      .Cfg           (XbarCfg),
      .rule_t        (axi_pkg::xbar_rule_64_t)
  ) i_axi_xbar (
      .clk_i                (clk_i),
      .rst_ni               (rst_n),
      .test_i               (1'b0),
      .slv_ports            (slave),
      .mst_ports            (master),
      .addr_map_i           (addr_map),
      .en_default_mst_port_i('0),
      .default_mst_port_i   ('0)
  );

  // ---------------------------------------------------------------- memory
  logic                req, we;
  logic [AxiAddrW-1:0] addr;
  logic [7:0]          be;
  logic [AxiDataW-1:0] wdata, rdata;

  axi2mem #(
      .AXI_ID_WIDTH  (IdWSlv),
      .AXI_ADDR_WIDTH(AxiAddrW),
      .AXI_DATA_WIDTH(AxiDataW),
      .AXI_USER_WIDTH(AxiUserW)
  ) i_axi2mem (
      .clk_i (clk_i),
      .rst_ni(rst_n),
      .slave (master[0]),
      .req_o (req),
      .we_o  (we),
      .addr_o(addr),
      .be_o  (be),
      .user_o(),
      .data_o(wdata),
      .user_i('0),
      .data_i(rdata)
  );

  mlkem_soc_bram #(
      .Words   (MemWords),
      .InitFile(InitFile)
  ) i_bram (
      .clk_i  (clk_i),
      .req_i  (req),
      .we_i   (we),
      .addr_i (addr[$clog2(MemWords)+2:3]),
      .wdata_i(wdata),
      .be_i   (be),
      .rdata_o(rdata)
  );

  // ---------------------------------------------------------------- UART
  logic                u_req, u_we;
  logic [AxiAddrW-1:0] u_addr;
  logic [7:0]          u_be;
  logic [AxiDataW-1:0] u_wdata, u_rdata;

  axi2mem #(
      .AXI_ID_WIDTH  (IdWSlv),
      .AXI_ADDR_WIDTH(AxiAddrW),
      .AXI_DATA_WIDTH(AxiDataW),
      .AXI_USER_WIDTH(AxiUserW)
  ) i_axi2uart (
      .clk_i (clk_i),
      .rst_ni(rst_n),
      .slave (master[1]),
      .req_o (u_req),
      .we_o  (u_we),
      .addr_o(u_addr),
      .be_o  (u_be),
      .user_o(),
      .data_o(u_wdata),
      .user_i('0),
      .data_i(u_rdata)
  );

  mlkem_soc_uart #(
      .ClkDiv(UartDiv)
  ) i_uart (
      .clk_i  (clk_i),
      .rst_ni (rst_n),
      .req_i  (u_req),
      .we_i   (u_we),
      .addr_i (u_addr[11:0]),
      .wdata_i(u_wdata),
      .be_i   (u_be),
      .rdata_o(u_rdata),
      .tx_o   (uart_tx_o)
  );

`ifndef SYNTHESIS
  // End of a test program: a non-zero write to tohost (bit 0 set, exit code in
  // the bits above), as the riscv-tests environment of sw/apps does.
  always_ff @(posedge clk_i) begin
    if (req && we && addr[AxiAddrW-1:3] == TohostAddr[AxiAddrW-1:3] && wdata[0]) begin
      $display("\n[soc] tohost = 0x%0h, exit code %0d", wdata, wdata >> 1);
      $finish;
    end
  end
`endif
endmodule
