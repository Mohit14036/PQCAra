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
//   Executor   - runs one queued instruction at a time on the poly memory.
//   LSU        - PLOAD/PSTORE between memory (own AXI master) and the poly memory.
//   Keccak     - KINIT/KABSORB/KSQUEEZE (sponge state kept between instructions)
//                and GENA/NOISE (sampling straight into a slot).
//   Poly unit  - NTT/INTT/BASEMUL/PADD/PSUB on the four raw ports of the banked
//                poly memory (two words per step).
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
  typedef enum logic [3:0] {
    S_IDLE,
    S_READ,   // issue memory reads for word w
    S_WRITE,  // combine read data and write back word w
    S_ZERO,
    S_LSU_GO,   // start the LSU with the latched operands
    S_LSU_WAIT, // LSU owns poly memory port A until it reports done
    S_KEC_GO,   // start the Keccak unit
    S_KEC_WAIT,
    S_POLY_GO,  // start the poly unit
    S_POLY_WAIT // poly unit owns all memory bank ports until done
  } state_e;

  state_e state_q, state_d;
  logic [6:0] op_q, op_d;
  desc_t desc_q, desc_d;
  logic [XLEN-1:0] arg_q, arg_d;
  logic [WordIdxW-1:0] w_q, w_d;
  coef_t rdc_d;
  logic done;

  // Poly memory ports: logical A/B, and the raw bank ports of the poly unit
  logic       poly_en[2][2], poly_we[2][2];
  bank_addr_t poly_addr[2][2];
  mem_data_t  poly_wdata[2][2], poly_rdata[2][2];
  logic a_en, a_we, b_en, b_we;
  mem_addr_t a_addr, b_addr;
  mem_data_t a_wdata, b_wdata, a_rdata, b_rdata;

  mlkem_cop_polymem i_polymem (
      .clk_i    (clk_i),
      .a_en_i   (a_en),
      .a_we_i   (a_we),
      .a_addr_i (a_addr),
      .a_wdata_i(a_wdata),
      .a_rdata_o(a_rdata),
      .b_en_i   (b_en),
      .b_we_i   (b_we),
      .b_addr_i (b_addr),
      .b_wdata_i(b_wdata),
      .b_rdata_o(b_rdata),
      // The poly unit owns all four bank ports while it runs.
      .raw_sel_i  (state_q == S_POLY_WAIT),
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
      .store_i    (op_e'(op_q) == PSTORE),
      .addr_i     (64'(arg_q)),
      .slot_i     ((op_e'(op_q) == PSTORE) ? desc_q.sa : desc_q.dst),
      .d_i        (desc_q.d),
      .cmp_i      (desc_q.cmp),
      .busy_o     (lsu_busy),
      .done_o     (lsu_done),
      .err_o      (lsu_err),
      .range_o    (lsu_range),
      .mem_en_o   (lsu_mem_en),
      .mem_we_o   (lsu_mem_we),
      .mem_addr_o (lsu_mem_addr),
      .mem_wdata_o(lsu_mem_wdata),
      .mem_rdata_i(a_rdata),
      .axi_req_o  (lsu_axi_req),
      .axi_resp_i (lsu_axi_resp)
  );

  // Keccak unit
  logic kec_start, kec_done;
  logic kec_mem_en[2], kec_mem_we[2];    // [0] -> port A, [1] -> port B
  mem_addr_t kec_mem_addr[2];
  mem_data_t kec_mem_wdata[2];

  mlkem_cop_keccak #(
      .axi_req_t (axi_req_t),
      .axi_resp_t(axi_resp_t)
  ) i_keccak (
      .clk_i     (clk_i),
      .rst_ni    (rst_ni),
      .start_i   (kec_start),
      .op_i      (3'(op_q - KINIT)),  // KINIT, KABSORB, KSQUEEZE, GENA, NOISE -> 0..4
      .mode_i    (desc_q.n1[1:0]),
      .addr_i    (64'(arg_q)),
      .len_i     (desc_q.len),
      .slot_i    (desc_q.dst),
      .imm0_i    (desc_q.n0),
      .imm1_i    (desc_q.n1),
      .done_o    (kec_done),
      .err_o     (kec_err),
      .mem_en_o   (kec_mem_en),
      .mem_we_o   (kec_mem_we),
      .mem_addr_o (kec_mem_addr),
      .mem_wdata_o(kec_mem_wdata),
      .axi_req_o (kec_axi_req),
      .axi_resp_i(kec_axi_resp)
  );

  // Poly unit (NTT / INTT / BASEMUL)
  logic poly_start, poly_done;

  mlkem_cop_poly i_poly (
      .clk_i    (clk_i),
      .rst_ni   (rst_ni),
      .start_i  (poly_start),
      .op_i     (3'(op_q - NTT)),  // NTT, INTT, BASEMUL, PADD, PSUB -> 0..4
      .dst_i    (desc_q.dst),
      .sa_i     (desc_q.sa),
      .sb_i     (desc_q.sb),
      .acc_i    (desc_q.acc),
      .done_o   (poly_done),
      .mem_en_o   (poly_en),
      .mem_we_o   (poly_we),
      .mem_addr_o (poly_addr),
      .mem_wdata_o(poly_wdata),
      .mem_rdata_i(poly_rdata)
  );

  // AXI master: owned by the unit whose instruction is executing.
  logic kec_owns_axi;
  assign kec_owns_axi = (state_q == S_KEC_GO) || (state_q == S_KEC_WAIT);
  always_comb begin
    axi_req_o    = kec_owns_axi ? kec_axi_req : lsu_axi_req;
    lsu_axi_resp = kec_owns_axi ? '0 : axi_resp_i;
    kec_axi_resp = kec_owns_axi ? axi_resp_i : '0;
  end

  entry_t head;
  assign head      = q_q[rptr_q];
  assign exec_idle = (state_q == S_IDLE);

  // Word holding coefficient n0 of a slot, and which half of it.
  logic [WordIdxW-1:0] coef_word;
  logic coef_hi;
  assign coef_word = desc_q.n0[7:1];
  assign coef_hi   = desc_q.n0[0];

  always_comb begin
    state_d = state_q;
    op_d    = op_q;
    desc_d  = desc_q;
    arg_d   = arg_q;
    w_d     = w_q;
    rdc_d   = rdc_q;
    pop     = 1'b0;
    done    = 1'b0;
    lsu_start = 1'b0;
    kec_start = 1'b0;
    poly_start = 1'b0;

    a_en = 1'b0; a_we = 1'b0; a_addr = '0; a_wdata = '0;
    b_en = 1'b0; b_we = 1'b0; b_addr = '0; b_wdata = '0;

    unique case (state_q)
      S_IDLE: begin
        // Take the head entry once CVA6 has decided its fate.
        if (cnt_q != '0 && (head.committed || head.killed)) begin
          pop = 1'b1;
          if (!head.killed) begin
            op_d   = head.op;
            desc_d = head.desc;
            arg_d  = head.rs1;
            w_d    = '0;
            unique case (op_e'(head.op))
              PZERO:         state_d = S_ZERO;
              PLOAD, PSTORE: state_d = S_LSU_GO;
              KINIT, KABSORB, KSQUEEZE, GENA, NOISE: state_d = S_KEC_GO;
              NTT, INTT, BASEMUL, PADD, PSUB: state_d = S_POLY_GO;
              default:       state_d = S_READ;
            endcase
          end
        end
      end

      S_ZERO: begin
        a_en = 1'b1; a_we = 1'b1;
        a_addr = {desc_q.dst, w_q};
        w_d = w_q + 1'b1;
        if (&w_q) begin
          state_d = S_IDLE;
          done    = 1'b1;
        end
      end

      S_READ: begin
        unique case (op_e'(op_q))
          PWRC: begin
            a_en = 1'b1; a_addr = {desc_q.dst, coef_word};
          end
          default: begin  // PRDC
            a_en = 1'b1; a_addr = {desc_q.sa, coef_word};
          end
        endcase
        state_d = S_WRITE;
      end

      S_WRITE: begin
        unique case (op_e'(op_q))
          PWRC: begin
            a_en = 1'b1; a_we = 1'b1;
            a_addr = {desc_q.dst, coef_word};
            a_wdata = coef_hi ? {coef_t'(arg_q), a_rdata[11:0]} : {a_rdata[23:12], coef_t'(arg_q)};
            state_d = S_IDLE;
            done    = 1'b1;
          end
          default: begin  // PRDC
            rdc_d   = coef_hi ? a_rdata[23:12] : a_rdata[11:0];
            state_d = S_IDLE;
            done    = 1'b1;
          end
        endcase
      end

      S_LSU_GO: begin
        lsu_start = 1'b1;
        state_d   = S_LSU_WAIT;
      end

      S_LSU_WAIT: begin
        a_en    = lsu_mem_en;
        a_we    = lsu_mem_we;
        a_addr  = lsu_mem_addr;
        a_wdata = lsu_mem_wdata;
        if (lsu_done) begin
          state_d = S_IDLE;
          done    = 1'b1;
        end
      end

      S_KEC_GO: begin
        kec_start = 1'b1;
        state_d   = S_KEC_WAIT;
      end

      S_KEC_WAIT: begin
        // GENA / NOISE write their polynomial through ports A and B.
        a_en    = kec_mem_en[0];
        a_we    = kec_mem_we[0];
        a_addr  = kec_mem_addr[0];
        a_wdata = kec_mem_wdata[0];
        b_en    = kec_mem_en[1];
        b_we    = kec_mem_we[1];
        b_addr  = kec_mem_addr[1];
        b_wdata = kec_mem_wdata[1];
        if (kec_done) begin
          state_d = S_IDLE;
          done    = 1'b1;
        end
      end

      S_POLY_GO: begin
        poly_start = 1'b1;
        state_d    = S_POLY_WAIT;
      end

      S_POLY_WAIT: begin
        // The memory takes the poly unit's raw bank ports in this state.
        if (poly_done) begin
          state_d = S_IDLE;
          done    = 1'b1;
        end
      end

      default: state_d = S_IDLE;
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
      op_q          <= '0;
      desc_q        <= '0;
      arg_q         <= '0;
      w_q           <= '0;
      rdc_q         <= '0;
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
      op_q          <= op_d;
      desc_q        <= desc_d;
      arg_q         <= arg_d;
      w_q           <= w_d;
      rdc_q         <= rdc_d;
      if (!exec_idle) busy_cyc_q <= busy_cyc_q + 1'b1;
      if (done) exec_cnt_q <= exec_cnt_q + 1'b1;
      if (pop && head.killed) kill_cnt_q <= kill_cnt_q + 1'b1;
    end
  end

endmodule
