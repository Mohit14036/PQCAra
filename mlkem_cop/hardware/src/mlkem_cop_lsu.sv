// Load/store unit of the ML-KEM co-processor (PLOAD / PSTORE).
//
// PLOAD : reads 32*d bytes from memory and writes one polynomial slot.
//         ByteDecode_d unpacks the little-endian bit stream into 256 d-bit
//         values; with cmp set each value goes through Decompress_d.
// PSTORE: reads one slot and writes 32*d bytes to memory. With cmp set each
//         coefficient goes through Compress_d first; ByteEncode_d packs the
//         d-bit values into the little-endian bit stream.
//
// Data path (vector load/store): a 192-bit bit buffer sits between the 64-bit
// AXI data channel and the poly memory, which moves one row of eight
// coefficients per cycle. Eight lanes decode/decompress (PLOAD) or
// compress/encode (PSTORE) a whole row at once, so the AXI channel (64 bits per
// beat) is the limit for every d >= 8 and a row per cycle (32 cycles) below it.
// PSTORE rows pass a three-stage pipeline between memory and buffer (Compress_d
// contains a wide multiplication); buffer space is reserved when a row is read.
// PLOAD rows pass two stages between buffer and memory: unpack (e), then
// Decompress_d (w). Both hold while the memory side port is not granted.
//
// AXI: one INCR burst in flight at a time, 64-bit beats, at most 16 beats, and
// never across a 4 KiB boundary. The start address must be 8-byte aligned.
// Any response other than OKAY sets err_o (sticky until reset).
//
// Arithmetic matches the C reference exactly:
//   Decompress_d(y) = (y*q + 2^(d-1)) >> d
//   Compress_d(x)   = ((x << d) + q/2) / q mod 2^d, with the division done as
//                     (n * 2580335) >> 33, exact for every n below 2^23 + 1665.

module mlkem_cop_lsu
  import mlkem_cop_pkg::*;
#(
    parameter type axi_req_t  = logic,
    parameter type axi_resp_t = logic
) (
    input  logic        clk_i,
    input  logic        rst_ni,
    // command
    input  logic        start_i,
    input  logic        store_i,   // 0: PLOAD, 1: PSTORE
    input  logic [63:0] addr_i,
    input  slot_t       slot_i,
    input  logic [3:0]  d_i,       // 1..12
    input  logic        cmp_i,
    output logic        busy_o,
    output logic        done_o,    // one-cycle pulse at completion
    output logic        err_o,
    output logic        range_o,   // PLOAD d = 12 without decompress wrote a coefficient >= q
    // poly memory side port: an access takes place only in a cycle with mem_gnt_i
    output logic        mem_en_o,
    output logic        mem_we_o,
    output mem_addr_t   mem_addr_o,
    output mem_data_t   mem_wdata_o,
    input  mem_data_t   mem_rdata_i,
    input  logic        mem_gnt_i,
    // AXI master
    output axi_req_t    axi_req_o,
    input  axi_resp_t   axi_resp_i
);

  localparam int unsigned BufW = 192;

  // ------------------------------------------------------------- arithmetic
  function automatic coef_t decompress(coef_t y, logic [3:0] d);
    logic [24:0] p;
    p = 25'(y) * 25'(Q) + (25'(1) << (d - 1));
    return coef_t'(p >> d);
  endfunction

  function automatic coef_t mask_d(coef_t x, logic [3:0] d);
    return (d >= 4'd12) ? x : (x & ((coef_t'(1) << d) - 1'b1));
  endfunction

  // ------------------------------------------------------------- state
  typedef enum logic [2:0] {
    IDLE,
    ADDR,   // present AR or AW for the next burst
    DATA,   // receive R beats (load) or send W beats (store)
    FINISH  // load: drain the bit buffer; store: wait for B responses
  } state_e;

  state_e state_q, state_d;
  logic store_q, cmp_q;
  logic [3:0] d_q;
  slot_t slot_q;
  logic [63:0] addr_q, addr_d;           // address of the next burst
  logic [7:0] beats_left_q, beats_left_d;  // beats not yet covered by an AR/AW
  logic [4:0] blen_q, blen_d;            // beats of the current burst
  logic [4:0] bcnt_q, bcnt_d;            // beats done in the current burst (store)
  logic [3:0] b_pend_q, b_pend_d;        // write bursts awaiting their B
  logic [5:0] rows_q, rows_d;            // memory rows read (store) or written (load), 0..32
  logic [5:0] ex_q, ex_d;                // load: rows unpacked from the bit buffer
  logic e_vld_q, w_vld_q;                // load: unpack and Decompress stage hold a row
  coef_t e_q[Lanes], e_d[Lanes];         // load: unpacked d-bit values
  mem_data_t w_row_q;                    // load: row to write
  logic adv, ext;                        // load: pipeline advances; a row is unpacked
  logic rd_issue;                        // store: memory row read issued this cycle
  logic [4:1] rd_vld_q;                  // store: row valid n cycles after its read
  logic [7:0] resv_q, resv_d;            // store: bits in the buffer or on the way to it
  logic chk_q;                           // load: check the row in chk_row_q against q
  mem_data_t chk_row_q;
  logic [BufW-1:0] buf_q, buf_d;
  logic [7:0] cnt_q, cnt_d;              // valid bits in buf_q
  logic err_q, err_d;

  logic [6:0] row_bits;                  // 8*d, bits of one row in the stream
  assign row_bits = {d_q, 3'b000};

  // Length of the next burst: up to 16 beats, stop at a 4 KiB boundary.
  logic [9:0] beats_to_4k;
  logic [7:0] next_blen;
  assign beats_to_4k = 10'((13'h1000 - {1'b0, addr_q[11:0]}) >> 3);
  always_comb begin
    next_blen = beats_left_q;
    if (next_blen > 8'd16) next_blen = 8'd16;
    if (10'(next_blen) > beats_to_4k) next_blen = 8'(beats_to_4k);
  end

  assign busy_o = (state_q != IDLE);
  assign err_o  = err_q;

  // ------------------------------------------------------------- Compress pipeline
  // 1: memory data, 2: n = (x << d) + q/2, 3: n * 2580335, 4: the same, registered
  // again so that the multiplier can use its internal register.
  // Without compression the coefficient passes unchanged (x_q).
  logic [23:0] n_q [Lanes];
  logic [45:0] m_q [Lanes], p_q[Lanes];
  coef_t       x_q [Lanes][2:4];
  always_ff @(posedge clk_i) begin
    for (int i = 0; i < Lanes; i++) begin
      n_q[i]    <= (24'(mem_rdata_i[12*i+:12]) << d_q) + 24'(Q / 2);
      m_q[i]    <= 46'(n_q[i]) * 46'(2580335);
      p_q[i]    <= m_q[i];
      x_q[i][2] <= mem_rdata_i[12*i+:12];
      x_q[i][3] <= x_q[i][2];
      x_q[i][4] <= x_q[i][3];
    end
  end

  // ------------------------------------------------------------- datapath
  logic r_fire, w_fire, ar_fire, aw_fire;
  logic append, consume;
  logic [MemDataW-1:0] app_bits;
  logic [6:0] app_n, con_n;
  coef_t c[Lanes];     // the row of coefficients moved this cycle
  logic [7:0] kept;    // bits left in the buffer after removal

  always_comb begin
    state_d      = state_q;
    addr_d       = addr_q;
    beats_left_d = beats_left_q;
    blen_d       = blen_q;
    bcnt_d       = bcnt_q;
    b_pend_d     = b_pend_q;
    rows_d       = rows_q;
    ex_d         = ex_q;
    e_d          = e_q;
    adv          = 1'b0;
    ext          = 1'b0;
    rd_issue     = 1'b0;
    resv_d       = resv_q;
    err_d        = err_q;
    done_o       = 1'b0;
    buf_d        = buf_q;
    cnt_d        = cnt_q;
    r_fire       = 1'b0;
    w_fire       = 1'b0;
    for (int i = 0; i < Lanes; i++) c[i] = '0;
    kept         = cnt_q;

    mem_en_o    = 1'b0;
    mem_we_o    = 1'b0;
    mem_addr_o  = {slot_q, row_t'(rows_q)};
    mem_wdata_o = '0;

    axi_req_o          = '0;
    axi_req_o.aw.addr  = addr_q;
    axi_req_o.aw.len   = 8'(next_blen - 1'b1);
    axi_req_o.aw.size  = 3'd3;
    axi_req_o.aw.burst = axi_pkg::BURST_INCR;
    axi_req_o.aw.cache = 4'b0010;
    axi_req_o.ar.addr  = addr_q;
    axi_req_o.ar.len   = 8'(next_blen - 1'b1);
    axi_req_o.ar.size  = 3'd3;
    axi_req_o.ar.burst = axi_pkg::BURST_INCR;
    axi_req_o.ar.cache = 4'b0010;
    axi_req_o.w.data   = buf_q[63:0];
    axi_req_o.w.strb   = '1;
    axi_req_o.w.last   = (bcnt_q == blen_q - 1'b1);
    axi_req_o.b_ready  = 1'b1;

    append   = 1'b0;
    consume  = 1'b0;
    app_bits = '0;
    app_n    = '0;
    con_n    = '0;

    // ---- address channel
    if (state_q == ADDR) begin
      if (store_q) axi_req_o.aw_valid = 1'b1;
      else axi_req_o.ar_valid = 1'b1;
    end
    ar_fire = axi_req_o.ar_valid && axi_resp_i.ar_ready;
    aw_fire = axi_req_o.aw_valid && axi_resp_i.aw_ready;
    if (ar_fire || aw_fire) begin
      addr_d       = addr_q + 64'({next_blen, 3'b000});
      beats_left_d = beats_left_q - next_blen;
      blen_d       = 5'(next_blen);
      bcnt_d       = '0;
      state_d      = DATA;
    end

    if (!store_q) begin
      // ================================================= PLOAD
      // Accept a beat when the buffer has room for 64 more bits. A row needs up
      // to 96 bits, so the buffer must be able to hold more than 64 + 95.
      axi_req_o.r_ready = (state_q == DATA) && (cnt_q <= 8'(BufW - 64));
      r_fire = axi_resp_i.r_valid && axi_req_o.r_ready;
      if (r_fire) begin
        append   = 1'b1;
        app_bits = MemDataW'(axi_resp_i.r.data);
        app_n    = 7'd64;
        if (axi_resp_i.r.resp != axi_pkg::RESP_OKAY) err_d = 1'b1;
        if (axi_resp_i.r.last) state_d = (beats_left_q == '0) ? FINISH : ADDR;
      end
      // Write the row of the last stage once the memory port is granted.
      adv = !w_vld_q || mem_gnt_i;
      if (w_vld_q && mem_gnt_i) begin
        mem_en_o    = 1'b1;
        mem_we_o    = 1'b1;
        mem_wdata_o = w_row_q;
        rows_d      = rows_q + 1'b1;
      end
      // Unpack one row (eight d-bit values) when 8*d bits are buffered.
      if (busy_o && adv && ex_q < 6'd32 && cnt_q >= 8'(row_bits)) begin
        for (int i = 0; i < Lanes; i++) e_d[i] = mask_d(coef_t'(buf_q >> (7'(i) * 7'(d_q))), d_q);
        ext     = 1'b1;
        consume = 1'b1;
        con_n   = row_bits;
        ex_d    = ex_q + 1'b1;
      end
      // One cycle after the last row, so that range_o is never later than done_o.
      if (state_q == FINISH && rows_q == 6'd32) begin
        state_d = IDLE;
        done_o  = 1'b1;
      end
    end else begin
      // ================================================= PSTORE
      // Read the next row if the buffer has room for it besides everything
      // already buffered or in the Compress pipeline.
      if (busy_o && rows_q < 6'd32 && (9'(resv_q) + 9'(row_bits) <= 9'(BufW)) && mem_gnt_i) begin
        mem_en_o = 1'b1;
        rd_issue = 1'b1;
        rows_d   = rows_q + 1'b1;
      end
      // End of the pipeline: pack the row into 8*d bits.
      if (rd_vld_q[4]) begin
        for (int i = 0; i < Lanes; i++) begin
          c[i] = mask_d(cmp_q ? coef_t'(p_q[i] >> 33) : x_q[i][4], d_q);
          app_bits = app_bits | (MemDataW'(c[i]) << (7'(i) * 7'(d_q)));
        end
        append = 1'b1;
        app_n  = row_bits;
      end
      // Send a beat when 64 bits are buffered.
      axi_req_o.w_valid = (state_q == DATA) && (cnt_q >= 8'd64);
      w_fire = axi_req_o.w_valid && axi_resp_i.w_ready;
      if (w_fire) begin
        consume = 1'b1;
        con_n   = 7'd64;
        bcnt_d  = bcnt_q + 1'b1;
        if (axi_req_o.w.last) state_d = (beats_left_q == '0) ? FINISH : ADDR;
      end
      resv_d = resv_q + (rd_issue ? 8'(row_bits) : 8'd0) - (w_fire ? 8'd64 : 8'd0);
      // Burst accounting for B responses.
      b_pend_d = b_pend_q + 4'(aw_fire) - 4'(axi_resp_i.b_valid);
      if (axi_resp_i.b_valid && axi_resp_i.b.resp != axi_pkg::RESP_OKAY) err_d = 1'b1;
      if (state_q == FINISH && b_pend_d == '0) begin
        state_d = IDLE;
        done_o  = 1'b1;
      end
    end

    // ---- bit buffer: remove con_n bits from the bottom, add app_n bits on top
    kept  = cnt_q - (consume ? 8'(con_n) : 8'd0);
    buf_d = consume ? (buf_q >> con_n) : buf_q;
    if (append) buf_d = buf_d | (BufW'(app_bits) << kept);
    cnt_d = kept + (append ? 8'(app_n) : 8'd0);

    // ---- start
    if (start_i && state_q == IDLE) begin
      state_d      = ADDR;
      addr_d       = addr_i;
      beats_left_d = 8'({d_i, 2'b00});  // 32*d bytes = 4*d beats
      rows_d       = '0;
      ex_d         = '0;
      b_pend_d     = '0;
      buf_d        = '0;
      cnt_d        = '0;
      resv_d       = '0;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q      <= IDLE;
      store_q      <= 1'b0;
      cmp_q        <= 1'b0;
      d_q          <= '0;
      slot_q       <= '0;
      addr_q       <= '0;
      beats_left_q <= '0;
      blen_q       <= '0;
      bcnt_q       <= '0;
      b_pend_q     <= '0;
      rows_q       <= '0;
      ex_q         <= '0;
      e_vld_q      <= 1'b0;
      w_vld_q      <= 1'b0;
      rd_vld_q     <= '0;
      resv_q       <= '0;
      chk_q        <= 1'b0;
      buf_q        <= '0;
      cnt_q        <= '0;
      err_q        <= 1'b0;
    end else begin
      state_q      <= state_d;
      addr_q       <= addr_d;
      beats_left_q <= beats_left_d;
      blen_q       <= blen_d;
      bcnt_q       <= bcnt_d;
      b_pend_q     <= b_pend_d;
      rows_q       <= rows_d;
      ex_q         <= ex_d;
      if (adv) begin
        e_vld_q <= ext;
        w_vld_q <= e_vld_q;
      end
      rd_vld_q     <= {rd_vld_q[3:1], rd_issue};
      resv_q       <= resv_d;
      chk_q        <= mem_we_o && (d_q == 4'd12) && !cmp_q;
      buf_q        <= buf_d;
      cnt_q        <= cnt_d;
      err_q        <= err_d;
      if (start_i && state_q == IDLE) begin
        store_q <= store_i;
        cmp_q   <= cmp_i;
        d_q     <= d_i;
        slot_q  <= slot_i;
      end
    end
  end

  // ByteDecode_12 does not reduce: report values >= q (encapsulation key check),
  // one cycle after the row is written.
  logic [Lanes-1:0] over_q;
  always_ff @(posedge clk_i) chk_row_q <= mem_wdata_o;

  // PLOAD data stages (validity in e_vld_q / w_vld_q).
  always_ff @(posedge clk_i) begin
    if (adv) begin
      e_q <= e_d;
      for (int i = 0; i < Lanes; i++) w_row_q[12*i+:12] <= cmp_q ? decompress(e_q[i], d_q) : e_q[i];
    end
  end
  for (genvar i = 0; i < Lanes; i++) begin : gen_range
    assign over_q[i] = chk_row_q[12*i+:12] >= coef_t'(Q);
  end
  assign range_o = chk_q && |over_q;

endmodule
