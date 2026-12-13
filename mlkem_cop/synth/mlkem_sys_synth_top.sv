// Synthesis wrapper of the whole processor: CVA6 (ariane) with the ML-KEM
// co-processor, configuration mlkem_cv64a6, without the SoC around it. Every
// input and output is registered here so that the memory interfaces are timed
// register to register; boot address and hart id are constants.

module mlkem_sys_synth_top (
    input  logic                                clk_i,
    input  logic                                rst_ni,
    input  logic [1:0]                          irq_i,
    input  logic                                ipi_i,
    input  logic                                time_irq_i,
    input  logic                                debug_req_i,
    output logic [$bits(ariane_axi::req_t)-1:0]  noc_req_o,
    input  logic [$bits(ariane_axi::resp_t)-1:0] noc_resp_i,
    output logic [$bits(ariane_axi::req_t)-1:0]  cop_req_o,
    input  logic [$bits(ariane_axi::resp_t)-1:0] cop_resp_i
);
  localparam config_pkg::cva6_cfg_t CVA6Cfg = build_config_pkg::build_config(cva6_config_pkg::cva6_cfg);

  logic [1:0] irq_q;
  logic ipi_q, time_irq_q, debug_req_q;
  ariane_axi::req_t  noc_req, cop_req;
  ariane_axi::resp_t noc_resp_q, cop_resp_q;

  always_ff @(posedge clk_i) begin
    irq_q       <= irq_i;
    ipi_q       <= ipi_i;
    time_irq_q  <= time_irq_i;
    debug_req_q <= debug_req_i;
    noc_resp_q  <= noc_resp_i;
    cop_resp_q  <= cop_resp_i;
    noc_req_o   <= noc_req;
    cop_req_o   <= cop_req;
  end

  ariane #(
      .CVA6Cfg   (CVA6Cfg),
      .noc_req_t (ariane_axi::req_t),
      .noc_resp_t(ariane_axi::resp_t)
  ) i_ariane (
      .clk_i        (clk_i),
      .rst_ni       (rst_ni),
      .boot_addr_i  (CVA6Cfg.VLEN'(ariane_soc::ROMBase)),
      .hart_id_i    ('0),
      .irq_i        (irq_q),
      .ipi_i        (ipi_q),
      .time_irq_i   (time_irq_q),
      .debug_req_i  (debug_req_q),
      .rvfi_probes_o(),
      .noc_req_o    (noc_req),
      .noc_resp_i   (noc_resp_q),
      .cop_req_o    (cop_req),
      .cop_resp_i   (cop_resp_q)
  );
endmodule
