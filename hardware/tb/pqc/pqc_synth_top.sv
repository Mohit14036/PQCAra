// pqc_synth_top.sv -- synthesis top for the PQC functional unit alone.
//
// Instantiates vfu_pqc exactly as vector_fus_stage.sv does inside lane.sv:
// the VFU-operation struct and the VRF address type are declared here the
// same way lane.sv declares them, so the synthesized unit has the real
// interface widths. Used by synth_vfu_pqc.sh.

module pqc_synth_top import ara_pkg::*; import cf_math_pkg::idx_width; #(
    parameter  int unsigned NrLanes = 2,
    parameter  int unsigned VLEN    = 65536,
    localparam int unsigned VLENB           = VLEN / 8,
    localparam int unsigned MaxVLenBPerLane = VLENB / NrLanes,
    localparam int unsigned VRFBSizePerLane = MaxVLenBPerLane * 32,
    localparam type         vaddr_t         = logic [$clog2(VRFBSizePerLane)-1:0],
    localparam type         vlen_t          = logic [$clog2(VLEN+1)-1:0],
    // Same fields and order as vfu_operation_t in lane.sv.
    localparam type         vfu_op_t        = struct packed {
      vid_t id;
      ara_op_e op;
      logic vm;
      logic use_vs1;
      logic use_vs2;
      logic use_vd_op;
      elen_t scalar_op;
      logic use_scalar_op;
      vfu_e vfu;
      logic [4:0] vd;
      logic use_vd;
      logic swap_vs2_vd_op;
      fpnew_pkg::roundmode_e fp_rm;
      logic wide_fp_imm;
      resize_e cvt_resize;
      vlen_t vl;
      vlen_t vstart;
      rvv_pkg::vtype_t vtype;
    }
  ) (
    input  logic                          clk_i,
    input  logic                          rst_ni,
    input  logic [idx_width(NrLanes)-1:0] lane_id_i,
    // The VFU-operation struct is exposed as a flat bus so the top has
    // plain ports; it is the same bits lane_sequencer drives.
    input  logic [$bits(vfu_op_t)-1:0]    vfu_operation_i,
    input  logic                          vfu_operation_valid_i,
    output logic                          pqc_ready_o,
    output logic [NrVInsn-1:0]            pqc_vinsn_done_o,
    input  elen_t [1:0]                   pqc_operand_i,
    input  logic  [1:0]                   pqc_operand_valid_i,
    output logic  [1:0]                   pqc_operand_ready_o,
    output logic                          pqc_result_req_o,
    output vid_t                          pqc_result_id_o,
    output vaddr_t                        pqc_result_addr_o,
    output elen_t                         pqc_result_wdata_o,
    output logic  [7:0]                   pqc_result_be_o,
    input  logic                          pqc_result_gnt_i
  );


  vfu_pqc #(
    .NrLanes        (NrLanes ),
    .VLEN           (VLEN    ),
    .vaddr_t        (vaddr_t ),
    .vfu_operation_t(vfu_op_t)
  ) i_vfu_pqc (
    .clk_i                (clk_i                       ),
    .rst_ni               (rst_ni                      ),
    .lane_id_i            (lane_id_i                   ),
    .vfu_operation_i      (vfu_op_t'(vfu_operation_i)  ),
    .vfu_operation_valid_i(vfu_operation_valid_i       ),
    .pqc_ready_o          (pqc_ready_o                 ),
    .pqc_vinsn_done_o     (pqc_vinsn_done_o            ),
    .pqc_operand_i        (pqc_operand_i               ),
    .pqc_operand_valid_i  (pqc_operand_valid_i         ),
    .pqc_operand_ready_o  (pqc_operand_ready_o         ),
    .pqc_result_req_o     (pqc_result_req_o            ),
    .pqc_result_id_o      (pqc_result_id_o             ),
    .pqc_result_addr_o    (pqc_result_addr_o           ),
    .pqc_result_wdata_o   (pqc_result_wdata_o          ),
    .pqc_result_be_o      (pqc_result_be_o             ),
    .pqc_result_gnt_i     (pqc_result_gnt_i            )
  );

endmodule
