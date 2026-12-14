// ML-KEM co-processor for CVA6, attached through the CV-X-IF port.
//
// Structure:
//   Front end  - decodes custom-0 instructions offered on the issue interface,
//                accepts the supported ones, puts them in an in-order work queue
//                and answers on the result interface.
//   Work queue - DEPTH entries; an entry may only execute after CVA6 has
//                committed it (commit_valid, commit_kill = 0). Killed entries
//                are dropped without effect.
//
// Commit protocol. Two CVA6 behaviours are supported:
//   - stock CVA6 commits every instruction in the cycle it is issued;
//   - the mlkem_cv64a6 configuration (Phase 7) commits an instruction when it
//     retires in the CVA6 commit stage, and on a pipeline flush (exception,
//     interrupt, ...) sends one commit with commit_kill = 1. A kill applies to
//     every queued entry that is not yet committed, because a CVA6 flush
//     removes every instruction that has not retired. Without this, an
//     instruction flushed after issue and executed again after the trap would
//     run twice (fatal for BASEMUL with acc, KABSORB, NTT in place, ...).
//   A kill also drops a pending PSYNC/PRDC answer: its transaction id is free
//   again in CVA6 and could belong to a new instruction.
//   PRDC only reads a slot, so it may execute before it is committed. It has
//   to: its result is needed before it can retire.
//   Executor   - takes queued instructions in order and runs up to two at a
//                time: one on the memory-side unit (LSU or Keccak) and one on
//                the poly unit, when they use different slots.
//   LSU        - PLOAD/PSTORE between memory (own AXI master) and the poly memory.
//   Keccak     - KINIT/KABSORB/KSQUEEZE (sponge state kept between instructions)
//                and GENA/NOISE (sampling straight into a slot).
//   Poly unit  - NTT/INTT/BASEMUL/PADD/PSUB: eight butterfly lanes on the four
//                raw ports of the banked poly memory (two rows per step).
//   Poly memory rows are vectors of eight coefficients; every unit reads and
//   writes whole rows.
//   The LSU and the Keccak unit share the AXI master; the one whose instruction
//   is executing owns it (each finishes all its transactions before done).
//
// Result protocol: CVA6 needs one result per accepted instruction before it can
// retire it. Instructions that do not write rd are acknowledged as soon as they
// are queued, so the CPU continues while the co-processor works. Instructions
// that write rd (PSYNC, PSTAT, PRDC) return their value in rd:
//   PSTAT answers at once; PSYNC and PRDC answer only after the queue has
//   drained, which makes them the synchronisation point for software.
// While a PSYNC/PRDC is pending no new instruction is accepted.
//
// Compressed instructions are never accepted.

module mlkem_cop
  import mlkem_cop_pkg::*;
#(
    parameter  int unsigned NrRgprPorts         = 2,
    parameter  int unsigned XLEN                = 64,
    parameter  int unsigned Depth               = 8,
    parameter  type         readregflags_t      = logic,
    parameter  type         writeregflags_t     = logic,
    parameter  type         id_t                = logic,
    parameter  type         hartid_t            = logic,
    parameter  type         x_compressed_req_t  = logic,
    parameter  type         x_compressed_resp_t = logic,
    parameter  type         x_issue_req_t       = logic,
    parameter  type         x_issue_resp_t      = logic,
    parameter  type         x_register_t        = logic,
    parameter  type         x_commit_t          = logic,
    parameter  type         x_result_t          = logic,
    parameter  type         cvxif_req_t         = logic,
    parameter  type         cvxif_resp_t        = logic,
    parameter  type         axi_req_t           = logic,
    parameter  type         axi_resp_t          = logic
) (
    input  logic        clk_i,
    input  logic        rst_ni,
    input  cvxif_req_t  cvxif_req_i,
    output cvxif_resp_t cvxif_resp_o,
    // AXI master for PLOAD / PSTORE
    output axi_req_t    axi_req_o,
    input  axi_resp_t   axi_resp_i
);

  localparam int unsigned PtrW = $clog2(Depth);

  // =====================================================================
  // Work queue
  // =====================================================================
  typedef struct packed {
    logic [6:0]      op;
    logic [XLEN-1:0] rs1;
    desc_t           desc;
    id_t             id;
    logic            committed;
    logic            killed;
  } entry_t;

  entry_t q_d[Depth], q_q[Depth];
  logic [PtrW-1:0] wptr_d, wptr_q, rptr_d, rptr_q;
  logic [PtrW:0] cnt_d, cnt_q;
  logic [Depth-1:0] live;           // entry holds a queued instruction

  // Distance of each entry from the head, modulo Depth. It has its own PtrW-bit
  // signal so that the subtraction wraps before it is compared with the wider
  // cnt_q; inside one expression the simulator may extend the operands first.
  logic [PtrW-1:0] head_dist[Depth];
  for (genvar i = 0; i < Depth; i++) begin : gen_live
    assign head_dist[i] = PtrW'(i) - rptr_q;
    assign live[i] = {1'b0, head_dist[i]} < cnt_q;
  end

  logic push, pop;
  entry_t push_entry;

  // =====================================================================
  // Front end: decode the offered instruction
  // =====================================================================
  logic [31:0] instr;
  logic [6:0] f7;
  logic is_ours, ops_ready, resp_free, sync_ready, issue_ok;
  logic [XLEN-1:0] rs1_val, rs2_val;

  assign instr   = cvxif_req_i.issue_req.instr;
  assign f7      = instr[31:25];
  assign is_ours = (instr[6:0] == OpcodeCustom0) && (instr[14:12] == 3'b000) && op_supported(f7);
  assign rs1_val = cvxif_req_i.register.rs[0];
  assign rs2_val = cvxif_req_i.register.rs[1];
  assign ops_ready = cvxif_req_i.register.rs_valid[0] && cvxif_req_i.register.rs_valid[1];

  // Result register and pending synchronisation
  logic resp_valid_q, resp_valid_d;
  x_result_t resp_q, resp_d;

  logic sync_pend_q, sync_pend_d;
  logic [6:0] sync_op_q, sync_op_d;
  id_t sync_id_q, sync_id_d;
  hartid_t sync_hartid_q, sync_hartid_d;
  logic [4:0] sync_rd_q, sync_rd_d;

  logic exec_idle;
  logic lsu_err, kec_err;
  // Sticky range flag of PLOAD d=12: set by the LSU, reported and cleared by PSYNC.
  logic lsu_range, range_q;
  logic [XLEN-1:0] status, busy_cyc_q, exec_cnt_q, kill_cnt_q, pstat_val;
  coef_t rdc_q;

  // The result register can take a new value next cycle if it is empty or
  // is being read by CVA6 this cycle.
  assign resp_free = !resp_valid_q || cvxif_req_i.result_ready;

  assign issue_ok = is_ours && ops_ready && !sync_pend_q && resp_free &&
                    (op_frontend_only(f7) || (cnt_q < (PtrW + 1)'(Depth)));

  always_comb begin
    cvxif_resp_o = '0;
    // Compressed interface: nothing is accepted.
    cvxif_resp_o.compressed_ready        = 1'b1;
    cvxif_resp_o.compressed_resp.accept  = 1'b0;
    cvxif_resp_o.compressed_resp.instr   = '0;
    // Issue interface. Foreign instructions are answered at once with
    // accept = 0 (CVA6 then raises an illegal-instruction exception).
    cvxif_resp_o.issue_ready             = is_ours ? issue_ok : 1'b1;
    cvxif_resp_o.issue_resp.accept       = is_ours;
    cvxif_resp_o.issue_resp.writeback    = is_ours && op_writes_rd(f7);
    cvxif_resp_o.issue_resp.register_read = is_ours ? '1 : '0;
    // Register interface is synchronous with issue in CVA6.
    cvxif_resp_o.register_ready          = cvxif_resp_o.issue_ready;
    // Result interface.
    cvxif_resp_o.result_valid            = resp_valid_q;
    cvxif_resp_o.result                  = resp_q;
  end

  logic issue_fire;
  assign issue_fire = cvxif_req_i.issue_valid && is_ours && issue_ok;

  // kill_all: a commit with commit_kill = 1 kills every uncommitted entry.
  // commit_now: stock CVA6 commits the instruction being issued in the same cycle.
  logic kill_all, commit_now;
  assign kill_all   = cvxif_req_i.commit_valid && cvxif_req_i.commit.commit_kill;
  assign commit_now = cvxif_req_i.commit_valid && !kill_all &&
                      (cvxif_req_i.commit.id == cvxif_req_i.issue_req.id);

  always_comb begin
    push_entry           = '0;
    push_entry.op        = f7;
    push_entry.rs1       = rs1_val;
    push_entry.desc      = desc_t'(rs2_val);
    push_entry.id        = cvxif_req_i.issue_req.id;
    push_entry.committed = commit_now || (op_e'(f7) == PRDC);
    push_entry.killed    = kill_all;
  end

  assign push = issue_fire && !op_frontend_only(f7);

  // PSTAT value
  always_comb begin
    status = '0;
    status[StBusy] = !exec_idle || (cnt_q != '0);
    status[StError] = lsu_err | kec_err;
    status[StRange] = range_q;
    status[StQLvl+:8] = 8'(cnt_q);
    unique case (rs2_val[1:0])
      2'(StatBusyCyc): pstat_val = busy_cyc_q;
      2'(StatExecCnt): pstat_val = exec_cnt_q;
      2'(StatKillCnt): pstat_val = kill_cnt_q;
      default:       pstat_val = status;
    endcase
  end

  // Result and synchronisation bookkeeping
  always_comb begin
    resp_valid_d  = resp_valid_q && !cvxif_req_i.result_ready;
    resp_d        = resp_q;
    sync_pend_d   = sync_pend_q;
    sync_op_d     = sync_op_q;
    sync_id_d     = sync_id_q;
    sync_hartid_d = sync_hartid_q;
    sync_rd_d     = sync_rd_q;

    if (kill_all) begin
      // The pending PSYNC/PRDC was flushed in CVA6: never answer it.
      sync_pend_d = 1'b0;
    end

    if (issue_fire) begin
      if (op_writes_rd(f7) && op_e'(f7) != PSTAT) begin
        // PSYNC / PRDC: answer once everything before it has finished.
        sync_pend_d   = 1'b1;
        sync_op_d     = f7;
        sync_id_d     = cvxif_req_i.issue_req.id;
        sync_hartid_d = cvxif_req_i.issue_req.hartid;
        sync_rd_d     = instr[11:7];
      end else begin
        // Immediate answer: PSTAT value, or an acknowledge without write.
        resp_valid_d  = 1'b1;
        resp_d        = '0;
        resp_d.hartid = cvxif_req_i.issue_req.hartid;
        resp_d.id     = cvxif_req_i.issue_req.id;
        resp_d.rd     = instr[11:7];
        resp_d.we     = (op_e'(f7) == PSTAT);
        resp_d.data   = pstat_val;
      end
    end else if (sync_pend_q && !kill_all && cnt_q == '0 && exec_idle && resp_free) begin
      sync_pend_d   = 1'b0;
      resp_valid_d  = 1'b1;
      resp_d        = '0;
      resp_d.hartid = sync_hartid_q;
      resp_d.id     = sync_id_q;
      resp_d.rd     = sync_rd_q;
      resp_d.we     = 1'b1;
      resp_d.data   = (op_e'(sync_op_q) == PRDC) ? XLEN'(rdc_q) : status;
    end
  end

  // The range flag is cleared when a PSYNC reports it (it covers the PLOADs
  // since the previous PSYNC).
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) range_q <= 1'b0;
    else if (lsu_range) range_q <= 1'b1;
    else if (sync_pend_q && !kill_all && cnt_q == '0 && exec_idle && resp_free &&
             !issue_fire && op_e'(sync_op_q) == PSYNC) range_q <= 1'b0;
  end

  // Queue pointers and commit tracking
  always_comb begin
    q_d    = q_q;
    wptr_d = wptr_q;
    rptr_d = rptr_q;
    cnt_d  = cnt_q;

    // A commit for an earlier issued, still uncommitted entry. Only live,
    // uncommitted entries are matched, so a transaction id reused by CVA6 after
    // an entry was committed cannot be confused with it. A kill marks every
    // live uncommitted entry.
    if (cvxif_req_i.commit_valid) begin
      for (int unsigned i = 0; i < Depth; i++) begin
        if (live[i] && !q_q[i].committed && !q_q[i].killed) begin
          if (kill_all) q_d[i].killed = 1'b1;
          else if (q_q[i].id == cvxif_req_i.commit.id) q_d[i].committed = 1'b1;
        end
      end
    end

    if (pop) begin
      rptr_d = rptr_q + 1'b1;
    end
    if (push) begin
      q_d[wptr_q] = push_entry;
      wptr_d      = wptr_q + 1'b1;
    end
    cnt_d = cnt_q + (PtrW + 1)'(push) - (PtrW + 1)'(pop);
  end

  // =====================================================================
  // Executor
  // =====================================================================
  // Instructions leave the queue in order and run on one of three engines:
  //   memory-side unit  PLOAD, PSTORE (LSU) and KINIT ... NOISE (Keccak); the
  //                     two share the AXI master, so one of them at a time
  //   poly unit         NTT, INTT, BASEMUL, PADD, PSUB
  //   simple ops        PZERO, PWRC, PRDC, run by the executor itself
  // The memory-side unit and the poly unit work at the same time, e.g. GENA of
  // the next matrix entry during BASEMUL of the current one. The head may start
  // on a free unit when it does not touch a slot the other unit is writing, or
  // write a slot the other unit uses (slot hazards; the units never share main
  // memory traffic, since the poly unit has none). Simple ops wait until both
  // units are idle. Results are therefore the same as with one instruction at a
  // time. The poly unit owns the raw bank ports; the LSU, the samplers and the
  // simple ops use the memory's side port, which takes any port the poly unit
  // leaves idle.
  function automatic logic is_mem_op(logic [6:0] op);
    return op_e'(op) inside {PLOAD, PSTORE, KINIT, KABSORB, KSQUEEZE, GENA, NOISE};
  endfunction

  function automatic logic is_kec_op(logic [6:0] op);
    return op_e'(op) inside {KINIT, KABSORB, KSQUEEZE, GENA, NOISE};
  endfunction

  function automatic logic is_poly_op(logic [6:0] op);
    return op_e'(op) inside {NTT, INTT, BASEMUL, PADD, PSUB};
  endfunction

  // Slot hazard between a memory-side instruction and a poly instruction.
  function automatic logic slot_clash(logic [6:0] mop, desc_t md, logic [6:0] pop_op, desc_t pd);
    logic m_wr, m_rd, p_ab;
    slot_t ms;
    m_wr = op_e'(mop) inside {PLOAD, GENA, NOISE};   // writes slot dst
    m_rd = op_e'(mop) == PSTORE;                     // reads slot sa
    ms   = m_rd ? md.sa : md.dst;
    p_ab = op_e'(pop_op) inside {BASEMUL, PADD, PSUB};  // also reads sa and sb
    return (m_wr && (ms == pd.dst || (p_ab && (ms == pd.sa || ms == pd.sb)))) ||
           (m_rd && ms == pd.dst);
  endfunction

  typedef enum logic [1:0] {
    S_IDLE,
    S_ZERO,   // PZERO: write zero rows
    S_READ,   // PWRC/PRDC: read the row holding coefficient n0
    S_WRITE   // PWRC: write the row back with the new coefficient; PRDC: answer
  } state_e;

  state_e state_q, state_d;
  logic [6:0] s_op_q, s_op_d;
  desc_t s_desc_q, s_desc_d;
  logic [XLEN-1:0] s_arg_q, s_arg_d;
  row_t w_q, w_d;
  coef_t rdc_d;
  logic s_done;

  // Memory-side unit and poly unit: busy flag, start pulse pending, operands.
  logic m_busy_q, m_busy_d, m_go_q, m_go_d;
  logic [6:0] m_op_q, m_op_d;
  desc_t m_desc_q, m_desc_d;
  logic [XLEN-1:0] m_arg_q, m_arg_d;
  logic p_busy_q, p_busy_d, p_go_q, p_go_d;
  logic [6:0] p_op_q, p_op_d;
  desc_t p_desc_q, p_desc_d;

  // Poly memory: side port and the raw bank ports of the poly unit
  logic       poly_en[2][2], poly_we[2][2];
  bank_addr_t poly_addr[2][2];
  mem_data_t  poly_wdata[2][2], poly_rdata[2][2];
  logic s_en, s_we, s_gnt;
  mem_addr_t s_addr;
  mem_data_t s_wdata, s_rdata;

  mlkem_cop_polymem i_polymem (
      .clk_i      (clk_i),
      .s_en_i     (s_en),
      .s_we_i     (s_we),
      .s_addr_i   (s_addr),
      .s_wdata_i  (s_wdata),
      .s_gnt_o    (s_gnt),
      .s_rdata_o  (s_rdata),
      .raw_en_i   (poly_en),
      .raw_we_i   (poly_we),
      .raw_addr_i (poly_addr),
      .raw_wdata_i(poly_wdata),
      .raw_rdata_o(poly_rdata)
  );

  // AXI request/response of each memory unit (merged below)
  axi_req_t lsu_axi_req, kec_axi_req;
  axi_resp_t lsu_axi_resp, kec_axi_resp;

  // Load/store unit
  logic lsu_start, lsu_done, lsu_busy;
  logic lsu_mem_en, lsu_mem_we;
  mem_addr_t lsu_mem_addr;
  mem_data_t lsu_mem_wdata;

  mlkem_cop_lsu #(
      .axi_req_t (axi_req_t),
      .axi_resp_t(axi_resp_t)
  ) i_lsu (
      .clk_i      (clk_i),
      .rst_ni     (rst_ni),
      .start_i    (lsu_start),
      .store_i    (op_e'(m_op_q) == PSTORE),
      .addr_i     (64'(m_arg_q)),
      .slot_i     ((op_e'(m_op_q) == PSTORE) ? m_desc_q.sa : m_desc_q.dst),
      .d_i        (m_desc_q.d),
      .cmp_i      (m_desc_q.cmp),
      .busy_o     (lsu_busy),
      .done_o     (lsu_done),
      .err_o      (lsu_err),
      .range_o    (lsu_range),
      .mem_en_o   (lsu_mem_en),
      .mem_we_o   (lsu_mem_we),
      .mem_addr_o (lsu_mem_addr),
      .mem_wdata_o(lsu_mem_wdata),
      .mem_rdata_i(s_rdata),
      .mem_gnt_i  (s_gnt),
      .axi_req_o  (lsu_axi_req),
      .axi_resp_i (lsu_axi_resp)
  );

  // Keccak unit
  logic kec_start, kec_done;
  logic kec_mem_en, kec_mem_we;
  mem_addr_t kec_mem_addr;
  mem_data_t kec_mem_wdata;

  mlkem_cop_keccak #(
      .axi_req_t (axi_req_t),
      .axi_resp_t(axi_resp_t)
  ) i_keccak (
      .clk_i      (clk_i),
      .rst_ni     (rst_ni),
      .start_i    (kec_start),
      .op_i       (3'(m_op_q - KINIT)),  // KINIT, KABSORB, KSQUEEZE, GENA, NOISE -> 0..4
      .mode_i     (m_desc_q.n1[1:0]),
      .addr_i     (64'(m_arg_q)),
      .len_i      (m_desc_q.len),
      .slot_i     (m_desc_q.dst),
      .imm0_i     (m_desc_q.n0),
      .imm1_i     (m_desc_q.n1),
      .done_o     (kec_done),
      .err_o      (kec_err),
      .mem_en_o   (kec_mem_en),
      .mem_we_o   (kec_mem_we),
      .mem_addr_o (kec_mem_addr),
      .mem_wdata_o(kec_mem_wdata),
      .mem_gnt_i  (s_gnt),
      .axi_req_o  (kec_axi_req),
      .axi_resp_i (kec_axi_resp)
  );

  // Poly unit (NTT / INTT / BASEMUL / PADD / PSUB)
  logic poly_start, poly_done;

  mlkem_cop_poly i_poly (
      .clk_i      (clk_i),
      .rst_ni     (rst_ni),
      .start_i    (poly_start),
      .op_i       (3'(p_op_q - NTT)),  // NTT, INTT, BASEMUL, PADD, PSUB -> 0..4
      .dst_i      (p_desc_q.dst),
      .sa_i       (p_desc_q.sa),
      .sb_i       (p_desc_q.sb),
      .acc_i      (p_desc_q.acc),
      .done_o     (poly_done),
      .mem_en_o   (poly_en),
      .mem_we_o   (poly_we),
      .mem_addr_o (poly_addr),
      .mem_wdata_o(poly_wdata),
      .mem_rdata_i(poly_rdata)
  );

  assign lsu_start  = m_go_q && !is_kec_op(m_op_q);
  assign kec_start  = m_go_q && is_kec_op(m_op_q);
  assign poly_start = p_go_q;

  // AXI master: owned by the memory-side unit that is running.
  logic kec_owns_axi;
  assign kec_owns_axi = m_busy_q && is_kec_op(m_op_q);
  always_comb begin
    axi_req_o    = kec_owns_axi ? kec_axi_req : lsu_axi_req;
    lsu_axi_resp = kec_owns_axi ? '0 : axi_resp_i;
    kec_axi_resp = kec_owns_axi ? axi_resp_i : '0;
  end

  entry_t head;
  logic head_ready, head_clash;
  assign head       = q_q[rptr_q];
  assign head_ready = (cnt_q != '0) && (head.committed || head.killed);
  assign head_clash = is_mem_op(head.op) ? (p_busy_q && slot_clash(head.op, head.desc, p_op_q, p_desc_q))
                                         : (m_busy_q && slot_clash(m_op_q, m_desc_q, head.op, head.desc));
  assign exec_idle  = (state_q == S_IDLE) && !m_busy_q && !p_busy_q;

  // Row holding coefficient n0 of a slot, and its lane in the row.
  row_t coef_row;
  logic [2:0] coef_lane;
  assign coef_row  = s_desc_q.n0[7:3];
  assign coef_lane = s_desc_q.n0[2:0];

  always_comb begin
    state_d   = state_q;
    s_op_d    = s_op_q;
    s_desc_d  = s_desc_q;
    s_arg_d   = s_arg_q;
    w_d       = w_q;
    rdc_d     = rdc_q;
    s_done    = 1'b0;
    m_busy_d  = m_busy_q && !(lsu_done || kec_done);
    m_go_d    = 1'b0;
    m_op_d    = m_op_q;
    m_desc_d  = m_desc_q;
    m_arg_d   = m_arg_q;
    p_busy_d  = p_busy_q && !poly_done;
    p_go_d    = 1'b0;
    p_op_d    = p_op_q;
    p_desc_d  = p_desc_q;
    pop       = 1'b0;

    // ---- dispatch the head entry once CVA6 has decided its fate
    if (head_ready) begin
      if (head.killed) begin
        pop = 1'b1;
      end else if (state_q == S_IDLE) begin
        if (is_mem_op(head.op)) begin
          if (!m_busy_q && !head_clash) begin
            pop      = 1'b1;
            m_busy_d = 1'b1;
            m_go_d   = 1'b1;
            m_op_d   = head.op;
            m_desc_d = head.desc;
            m_arg_d  = head.rs1;
          end
        end else if (is_poly_op(head.op)) begin
          if (!p_busy_q && !head_clash) begin
            pop      = 1'b1;
            p_busy_d = 1'b1;
            p_go_d   = 1'b1;
            p_op_d   = head.op;
            p_desc_d = head.desc;
          end
        end else if (!m_busy_q && !p_busy_q) begin
          pop      = 1'b1;
          s_op_d   = head.op;
          s_desc_d = head.desc;
          s_arg_d  = head.rs1;
          w_d      = '0;
          state_d  = (op_e'(head.op) == PZERO) ? S_ZERO : S_READ;
        end
      end
    end

    // ---- side port of the poly memory: simple op, else the memory-side unit
    s_en = 1'b0; s_we = 1'b0; s_addr = '0; s_wdata = '0;
    if (m_busy_q) begin
      s_en    = is_kec_op(m_op_q) ? kec_mem_en    : lsu_mem_en;
      s_we    = is_kec_op(m_op_q) ? kec_mem_we    : lsu_mem_we;
      s_addr  = is_kec_op(m_op_q) ? kec_mem_addr  : lsu_mem_addr;
      s_wdata = is_kec_op(m_op_q) ? kec_mem_wdata : lsu_mem_wdata;
    end

    // ---- simple ops (both units are idle, so the side port is always granted)
    unique case (state_q)
      S_ZERO: begin
        s_en = 1'b1; s_we = 1'b1;
        s_addr = {s_desc_q.dst, w_q};
        w_d = w_q + 1'b1;
        if (&w_q) begin
          state_d = S_IDLE;
          s_done  = 1'b1;
        end
      end

      S_READ: begin
        s_en    = 1'b1;
        s_addr  = {(op_e'(s_op_q) == PWRC) ? s_desc_q.dst : s_desc_q.sa, coef_row};
        state_d = S_WRITE;
      end

      S_WRITE: begin
        if (op_e'(s_op_q) == PWRC) begin
          s_en = 1'b1; s_we = 1'b1;
          s_addr  = {s_desc_q.dst, coef_row};
          s_wdata = s_rdata;
          s_wdata[12*coef_lane+:12] = coef_t'(s_arg_q);
        end else begin  // PRDC
          rdc_d = s_rdata[12*coef_lane+:12];
        end
        state_d = S_IDLE;
        s_done  = 1'b1;
      end

      default: ;
    endcase
  end

  // =====================================================================
  // Registers
  // =====================================================================
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      for (int unsigned i = 0; i < Depth; i++) q_q[i] <= '0;
      wptr_q        <= '0;
      rptr_q        <= '0;
      cnt_q         <= '0;
      resp_valid_q  <= 1'b0;
      resp_q        <= '0;
      sync_pend_q   <= 1'b0;
      sync_op_q     <= '0;
      sync_id_q     <= '0;
      sync_hartid_q <= '0;
      sync_rd_q     <= '0;
      state_q       <= S_IDLE;
      s_op_q        <= '0;
      s_desc_q      <= '0;
      s_arg_q       <= '0;
      w_q           <= '0;
      rdc_q         <= '0;
      m_busy_q      <= 1'b0;
      m_go_q        <= 1'b0;
      m_op_q        <= '0;
      m_desc_q      <= '0;
      m_arg_q       <= '0;
      p_busy_q      <= 1'b0;
      p_go_q        <= 1'b0;
      p_op_q        <= '0;
      p_desc_q      <= '0;
      busy_cyc_q    <= '0;
      exec_cnt_q    <= '0;
      kill_cnt_q    <= '0;
    end else begin
      q_q           <= q_d;
      wptr_q        <= wptr_d;
      rptr_q        <= rptr_d;
      cnt_q         <= cnt_d;
      resp_valid_q  <= resp_valid_d;
      resp_q        <= resp_d;
      sync_pend_q   <= sync_pend_d;
      sync_op_q     <= sync_op_d;
      sync_id_q     <= sync_id_d;
      sync_hartid_q <= sync_hartid_d;
      sync_rd_q     <= sync_rd_d;
      state_q       <= state_d;
      s_op_q        <= s_op_d;
      s_desc_q      <= s_desc_d;
      s_arg_q       <= s_arg_d;
      w_q           <= w_d;
      rdc_q         <= rdc_d;
      m_busy_q      <= m_busy_d;
      m_go_q        <= m_go_d;
      m_op_q        <= m_op_d;
      m_desc_q      <= m_desc_d;
      m_arg_q       <= m_arg_d;
      p_busy_q      <= p_busy_d;
      p_go_q        <= p_go_d;
      p_op_q        <= p_op_d;
      p_desc_q      <= p_desc_d;
      if (!exec_idle) busy_cyc_q <= busy_cyc_q + 1'b1;
      exec_cnt_q <= exec_cnt_q + XLEN'(s_done) + XLEN'(lsu_done || kec_done) + XLEN'(poly_done);
      if (pop && head.killed) kill_cnt_q <= kill_cnt_q + 1'b1;
    end
  end

endmodule
