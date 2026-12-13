// Synthesis wrapper: the ML-KEM co-processor alone, with the CV-X-IF and AXI
// types of the mlkem_cv64a6 configuration. Every input and output is registered
// here, so all paths through the interfaces are timed register to register.
// The wrapper's own registers are reported separately from i_cop.
`include "cvxif_types.svh"

package mlkem_cop_synth_pkg;
  localparam config_pkg::cva6_cfg_t Cfg = build_config_pkg::build_config(cva6_config_pkg::cva6_cfg);
  typedef `READREGFLAGS_T(Cfg) readregflags_t;
  typedef `WRITEREGFLAGS_T(Cfg) writeregflags_t;
  typedef `ID_T(Cfg) id_t;
  typedef `HARTID_T(Cfg) hartid_t;
  typedef `X_COMPRESSED_REQ_T(Cfg, hartid_t) x_compressed_req_t;
  typedef `X_COMPRESSED_RESP_T(Cfg) x_compressed_resp_t;
  typedef `X_ISSUE_REQ_T(Cfg, hartid_t, id_t) x_issue_req_t;
  typedef `X_ISSUE_RESP_T(Cfg, writeregflags_t, readregflags_t) x_issue_resp_t;
  typedef `X_REGISTER_T(Cfg, hartid_t, id_t, readregflags_t) x_register_t;
  typedef `X_COMMIT_T(Cfg, hartid_t, id_t) x_commit_t;
  typedef `X_RESULT_T(Cfg, hartid_t, id_t, writeregflags_t) x_result_t;
  typedef `CVXIF_REQ_T(Cfg, x_compressed_req_t, x_issue_req_t, x_register_t, x_commit_t) cvxif_req_t;
  typedef `CVXIF_RESP_T(Cfg, x_compressed_resp_t, x_issue_resp_t, x_result_t) cvxif_resp_t;
endpackage

module mlkem_cop_synth_top
  import mlkem_cop_synth_pkg::*;
(
    input  logic                                clk_i,
    input  logic                                rst_ni,
    input  logic [$bits(cvxif_req_t)-1:0]        cvxif_req_i,
    output logic [$bits(cvxif_resp_t)-1:0]       cvxif_resp_o,
    output logic [$bits(ariane_axi::req_t)-1:0]  axi_req_o,
    input  logic [$bits(ariane_axi::resp_t)-1:0] axi_resp_i
);
  cvxif_req_t        req_q;
  cvxif_resp_t       resp;
  ariane_axi::req_t  axi_req;
  ariane_axi::resp_t axi_resp_q;

  always_ff @(posedge clk_i) begin
    req_q        <= cvxif_req_i;
    axi_resp_q   <= axi_resp_i;
    cvxif_resp_o <= resp;
    axi_req_o    <= axi_req;
  end

  mlkem_cop #(
      .NrRgprPorts        (Cfg.NrRgprPorts),
      .XLEN               (Cfg.XLEN),
      .readregflags_t     (readregflags_t),
      .writeregflags_t    (writeregflags_t),
      .id_t               (id_t),
      .hartid_t           (hartid_t),
      .x_compressed_req_t (x_compressed_req_t),
      .x_compressed_resp_t(x_compressed_resp_t),
      .x_issue_req_t      (x_issue_req_t),
      .x_issue_resp_t     (x_issue_resp_t),
      .x_register_t       (x_register_t),
      .x_commit_t         (x_commit_t),
      .x_result_t         (x_result_t),
      .cvxif_req_t        (cvxif_req_t),
      .cvxif_resp_t       (cvxif_resp_t),
      .axi_req_t          (ariane_axi::req_t),
      .axi_resp_t         (ariane_axi::resp_t)
  ) i_cop (
      .clk_i       (clk_i),
      .rst_ni      (rst_ni),
      .cvxif_req_i (req_q),
      .cvxif_resp_o(resp),
      .axi_req_o   (axi_req),
      .axi_resp_i  (axi_resp_q)
  );
endmodule
