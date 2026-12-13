// Keccak unit of the ML-KEM co-processor.
//
//   KINIT    mode            reset the sponge: 0 SHA3-256, 1 SHA3-512,
//                            2 SHAKE128, 3 SHAKE256
//   KABSORB  addr, len       absorb len bytes read from memory at addr
//   KSQUEEZE addr, len       squeeze len bytes into memory at addr (the first
//                            squeeze pads and permutes)
//   GENA     addr, slot, j, i  slot = SampleNTT(SHAKE128(rho || j || i)),
//                            rho = 32 bytes at addr (FIPS 203 Algorithm 7)
//   NOISE    addr, slot, N, eta  slot = CBD_eta(SHAKE256(sigma || N)),
//                            sigma = 32 bytes at addr, 64*eta bytes squeezed
//                            (PRF + Algorithm 8)
//
// The sponge state stays in the unit between KINIT/KABSORB/KSQUEEZE, so a hash
// over several buffers is KINIT, KABSORB, ..., KSQUEEZE. GENA and NOISE start a
// new sponge of their own and leave it in an undefined state afterwards.
// Memory addresses may have any byte alignment.
//
// Sampling: squeezed bytes enter a 128-bit buffer (up to 8 per cycle).
//   GENA  takes 6 bytes per cycle: two groups of 3 bytes, each giving
//         d1 = b0 + 256*(b1 mod 16) and d2 = b1/16 + 16*b2. Values below q are
//         kept in order (at most 256 in total, as sample_ntt() stops) and
//         written two coefficients per poly memory word, up to two words per
//         cycle (memory ports A and B).
//   NOISE takes 8*eta bits per cycle and writes two words, four CBD
//         coefficients (x - y mod q, x and y the bit counts of eta-bit groups).
//
// done_o pulses one cycle after the instruction has finished, which for
// KSQUEEZE includes every write response.

module mlkem_cop_keccak
  import mlkem_cop_pkg::*;
#(
    parameter type axi_req_t  = logic,
    parameter type axi_resp_t = logic
) (
    input  logic        clk_i,
    input  logic        rst_ni,
    input  logic        start_i,
    input  logic [2:0]  op_i,     // 0 KINIT, 1 KABSORB, 2 KSQUEEZE, 3 GENA, 4 NOISE
    input  logic [1:0]  mode_i,   // KINIT mode
    input  logic [63:0] addr_i,
    input  logic [23:0] len_i,
    input  slot_t       slot_i,   // GENA / NOISE destination
    input  logic [7:0]  imm0_i,   // GENA j, NOISE N
    input  logic [7:0]  imm1_i,   // GENA i, NOISE eta
    output logic        done_o,
    output logic        err_o,
    // poly memory write ports (GENA / NOISE): [0] = port A, word w; [1] = port B, word w+1
    output logic        mem_en_o   [2],
    output logic        mem_we_o   [2],
    output mem_addr_t   mem_addr_o [2],
    output mem_data_t   mem_wdata_o[2],
    // AXI master
    output axi_req_t    axi_req_o,
    input  axi_resp_t   axi_resp_i
);

  localparam logic [2:0] OpInit = 3'd0, OpAbsorb = 3'd1, OpSqueeze = 3'd2,
                         OpGenA = 3'd3, OpNoise = 3'd4;

  typedef enum logic [2:0] {
    P_IDLE,
    P_INIT,     // reset the sponge
    P_ABSORB,   // memory -> sponge
    P_IMM,      // GENA / NOISE: absorb the index bytes
    P_SQUEEZE,  // sponge -> memory
    P_SAMPLE    // GENA / NOISE: sponge -> sampler -> poly memory
  } phase_e;

  phase_e ph_q, ph_d;
  logic [2:0] op_q;
  logic [1:0] mode_q;
  slot_t slot_q;
  logic [7:0] imm0_q, imm1_q;
  logic [23:0] rem_q, rem_d;  // bytes still to squeeze (KSQUEEZE)

  // ------------------------------------------------------------ sponge core
  logic core_init, core_in_valid, core_out_req, core_busy;
  logic [1:0] core_mode;
  logic [3:0] core_in_max, core_in_n, core_out_n, core_take;
  logic [63:0] core_in_data, core_out_data;

  mlkem_cop_keccak_core i_core (
      .clk_i     (clk_i),
      .rst_ni    (rst_ni),
      .init_i    (core_init),
      .mode_i    (core_mode),
      .in_valid_i(core_in_valid),
      .in_data_i (core_in_data),
      .in_n_i    (core_in_n),
      .in_max_o  (core_in_max),
      .out_req_i (core_out_req),
      .out_data_o(core_out_data),
      .out_n_o   (core_out_n),
      .out_take_i(core_take),
      .busy_o    (core_busy)
  );

  // ------------------------------------------------------------ memory streams
  logic [4:0] rd_avail;
  logic [63:0] rd_data;
  logic [3:0] rd_take, wr_space, wr_put;
  logic rd_busy, rd_err, wr_busy, wr_err, rd_start;
  axi_req_t rd_req, wr_req;

  assign rd_start = start_i && (op_i == OpAbsorb || op_i == OpGenA || op_i == OpNoise);

  mlkem_cop_rd_stream #(
      .axi_req_t (axi_req_t),
      .axi_resp_t(axi_resp_t)
  ) i_rd (
      .clk_i     (clk_i),
      .rst_ni    (rst_ni),
      .start_i   (rd_start),
      .addr_i    (addr_i),
      .len_i     ((op_i == OpAbsorb) ? len_i : 24'd32),  // rho / sigma are 32 bytes
      .avail_o   (rd_avail),
      .data_o    (rd_data),
      .take_i    (rd_take),
      .busy_o    (rd_busy),
      .err_o     (rd_err),
      .axi_req_o (rd_req),
      .axi_resp_i(axi_resp_i)
  );

  mlkem_cop_wr_stream #(
      .axi_req_t (axi_req_t),
      .axi_resp_t(axi_resp_t)
  ) i_wr (
      .clk_i     (clk_i),
      .rst_ni    (rst_ni),
      .start_i   (start_i && op_i == OpSqueeze),
      .addr_i    (addr_i),
      .len_i     (len_i),
      .space_o   (wr_space),
      .put_data_i(core_out_data),
      .put_n_i   (wr_put),
      .busy_o    (wr_busy),
      .err_o     (wr_err),
      .axi_req_o (wr_req),
      .axi_resp_i(axi_resp_i)
  );

  // The reader drives only AR/R, the writer only AW/W/B.
  always_comb begin
    axi_req_o          = wr_req;
    axi_req_o.ar       = rd_req.ar;
    axi_req_o.ar_valid = rd_req.ar_valid;
    axi_req_o.r_ready  = rd_req.r_ready;
  end

  assign err_o = rd_err | wr_err;

  // ------------------------------------------------------------ sampler state
  logic [127:0] sb_q, sb_d;          // squeezed bits, oldest at bit 0
  logic [7:0] sc_q, sc_d;            // valid bits in sb_q
  coef_t [7:0] cb_q, cb_d;           // GENA: accepted coefficients not yet written
  logic [3:0] cc_q, cc_d;            // entries in cb_q
  logic [8:0] n_q, n_d;              // GENA: coefficients accepted so far
  logic [7:0] w_q, w_d;              // poly memory words written

  logic [3:0] pull_n;                // bytes moved from the sponge into sb this cycle
  logic [6:0] con_n;                 // bits removed from sb this cycle
  logic [7:0] kept;
  logic [5:0] eta8;                  // 8*eta: NOISE bits per two words

  assign eta8 = {imm1_q[2:0], 3'b000};

  // Centred binomial value of one coefficient from 2*eta bits (eta = 2 or 3).
  function automatic coef_t cbd(logic [5:0] bits, logic [7:0] eta);
    logic [1:0] x, y;
    if (eta == 8'd3) begin
      x = 2'(bits[0]) + 2'(bits[1]) + 2'(bits[2]);
      y = 2'(bits[3]) + 2'(bits[4]) + 2'(bits[5]);
    end else begin
      x = 2'(bits[0]) + 2'(bits[1]);
      y = 2'(bits[2]) + 2'(bits[3]);
    end
    return (x >= y) ? coef_t'(x) - coef_t'(y) : coef_t'(Q) - (coef_t'(y) - coef_t'(x));
  endfunction

  // ------------------------------------------------------------ control
  always_comb begin
    logic [3:0][11:0] cand;
    logic [3:0] acc;
    logic [3:0] take_n, k;
    logic [8:0] room;
    logic [1:0] wr_n;
    logic [5:0] bits0, bits1, bits2, bits3;

    ph_d  = ph_q;
    rem_d = rem_q;
    done_o = 1'b0;

    core_init     = 1'b0;
    core_mode     = mode_q;
    core_in_valid = 1'b0;
    core_in_data  = rd_data;
    core_in_n     = '0;
    core_out_req  = 1'b0;
    core_take     = '0;
    rd_take       = '0;
    wr_put        = '0;

    for (int i = 0; i < 2; i++) begin
      mem_en_o[i]    = 1'b0;
      mem_we_o[i]    = 1'b0;
      mem_addr_o[i]  = {slot_q, WordIdxW'(w_q + 8'(i))};
      mem_wdata_o[i] = '0;
    end

    sb_d  = sb_q;
    sc_d  = sc_q;
    cb_d  = cb_q;
    cc_d  = cc_q;
    n_d   = n_q;
    w_d   = w_q;
    pull_n = '0;
    con_n  = '0;
    cand = '0; acc = '0; take_n = '0; k = '0; room = '0; wr_n = '0;
    bits0 = '0; bits1 = '0; bits2 = '0; bits3 = '0;
    kept = sc_q;

    unique case (ph_q)
      P_INIT: begin
        core_init = 1'b1;
        core_mode = (op_q == OpGenA) ? 2'd2 : (op_q == OpNoise) ? 2'd3 : mode_q;
        if (op_q == OpInit) begin
          ph_d   = P_IDLE;
          done_o = 1'b1;
        end else begin
          ph_d = P_ABSORB;
        end
      end

      P_ABSORB: begin
        // As many buffered bytes as the current lane can take.
        core_in_n = (5'(core_in_max) < rd_avail) ? core_in_max : 4'(rd_avail);
        core_in_valid = (core_in_n != '0);
        rd_take = core_in_n;
        if (!rd_busy && !core_busy) begin
          if (op_q == OpAbsorb) begin
            ph_d   = P_IDLE;
            done_o = 1'b1;
          end else begin
            ph_d = P_IMM;
          end
        end
      end

      P_IMM: begin
        // GENA appends j and i, NOISE appends N (position 32, same lane).
        core_in_data = {48'd0, imm1_q, imm0_q};
        core_in_n    = (op_q == OpGenA) ? 4'd2 : 4'd1;
        if (core_in_max >= core_in_n) begin
          core_in_valid = 1'b1;
          ph_d = P_SAMPLE;
          // The buffer update ORs new bytes above the valid bits, so every bit
          // above sc must be zero: clear what the previous GENA/NOISE left.
          sb_d = '0;
          sc_d = '0;
          cc_d = '0;
          n_d  = '0;
          w_d  = '0;
        end
      end

      P_SQUEEZE: begin
        core_out_req = (rem_q != '0);
        wr_put    = (core_out_n < wr_space) ? core_out_n : wr_space;
        core_take = wr_put;
        rem_d     = rem_q - 24'(wr_put);
        if (rem_q == '0 && !wr_busy) begin
          ph_d   = P_IDLE;
          done_o = 1'b1;
        end
      end

      P_SAMPLE: begin
        if (op_q == OpGenA) begin
          // Write up to two words of accepted coefficients (cb[0] is the oldest).
          wr_n = (cc_q >= 4'd4) ? 2'd2 : (cc_q >= 4'd2) ? 2'd1 : 2'd0;
          for (int i = 0; i < 2; i++) begin
            if (2'(i) < wr_n) begin
              mem_en_o[i]    = 1'b1;
              mem_we_o[i]    = 1'b1;
              mem_wdata_o[i] = {cb_q[2*i+1], cb_q[2*i]};
            end
          end
          cb_d = cb_q >> (24 * wr_n);
          cc_d = cc_q - {wr_n, 1'b0};
          w_d  = w_q + 8'(wr_n);
          // Examine 6 more bytes if the buffer has room for four more values.
          if (cc_d <= 4'd4 && sc_q >= 8'd48 && n_q < 9'd256) begin
            // bytes b0..b5 -> d1 = {b1[3:0], b0}, d2 = {b2, b1[7:4]}, same for b3..b5
            cand[0] = {sb_q[11:8],  sb_q[7:0]};
            cand[1] = {sb_q[23:16], sb_q[15:12]};
            cand[2] = {sb_q[35:32], sb_q[31:24]};
            cand[3] = {sb_q[47:40], sb_q[39:36]};
            room = 9'd256 - n_q;
            k = cc_d;
            for (int i = 0; i < 4; i++) begin
              acc[i] = (cand[i] < 12'(Q)) && (9'(take_n) < room);
              if (acc[i]) begin
                cb_d[k[2:0]] = cand[i];
                k      = k + 4'd1;
                take_n = take_n + 4'd1;
              end
            end
            cc_d  = cc_d + take_n;
            n_d   = n_q + 9'(take_n);
            con_n = 7'd48;
          end
        end else begin
          // NOISE: four coefficients (two words) from 8*eta bits.
          if (sc_q >= 8'(eta8) && w_q < 8'd128) begin
            if (imm1_q == 8'd3) begin
              bits0 = sb_q[5:0];   bits1 = sb_q[11:6];
              bits2 = sb_q[17:12]; bits3 = sb_q[23:18];
            end else begin
              bits0 = {2'b00, sb_q[3:0]};   bits1 = {2'b00, sb_q[7:4]};
              bits2 = {2'b00, sb_q[11:8]};  bits3 = {2'b00, sb_q[15:12]};
            end
            for (int i = 0; i < 2; i++) begin
              mem_en_o[i] = 1'b1;
              mem_we_o[i] = 1'b1;
            end
            mem_wdata_o[0] = {cbd(bits1, imm1_q), cbd(bits0, imm1_q)};
            mem_wdata_o[1] = {cbd(bits3, imm1_q), cbd(bits2, imm1_q)};
            w_d   = w_q + 8'd2;
            con_n = 7'(eta8);
          end
        end
        // Keep squeezing into the bit buffer while it has room for 8 bytes.
        core_out_req = (w_q < 8'd128);
        if (sc_q <= 8'd64) begin
          pull_n    = core_out_n;
          core_take = core_out_n;
        end
        kept = sc_q - 8'(con_n);
        sb_d = (sb_q >> con_n) | (128'(core_out_data) << kept);
        sc_d = kept + {1'b0, pull_n, 3'b000};
        if (pull_n == '0) sb_d = sb_q >> con_n;
        if (w_q == 8'd128) begin
          ph_d   = P_IDLE;
          done_o = 1'b1;
        end
      end

      default: ;
    endcase

    if (start_i) begin
      rem_d = len_i;
      unique case (op_i)
        OpAbsorb:  ph_d = P_ABSORB;
        OpSqueeze: ph_d = P_SQUEEZE;
        default:   ph_d = P_INIT;  // KINIT, GENA, NOISE
      endcase
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      ph_q   <= P_IDLE;
      op_q   <= OpInit;
      mode_q <= '0;
      slot_q <= '0;
      imm0_q <= '0;
      imm1_q <= '0;
      rem_q  <= '0;
      sb_q   <= '0;
      sc_q   <= '0;
      cb_q   <= '0;
      cc_q   <= '0;
      n_q    <= '0;
      w_q    <= '0;
    end else begin
      ph_q  <= ph_d;
      rem_q <= rem_d;
      sb_q  <= sb_d;
      sc_q  <= sc_d;
      cb_q  <= cb_d;
      cc_q  <= cc_d;
      n_q   <= n_d;
      w_q   <= w_d;
      if (start_i) begin
        op_q   <= op_i;
        mode_q <= mode_i;
        slot_q <= slot_i;
        imm0_q <= imm0_i;
        imm1_q <= imm1_i;
      end
    end
  end

endmodule
