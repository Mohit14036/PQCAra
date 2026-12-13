// Byte-stream DMA engines of the ML-KEM co-processor.
//
// mlkem_cop_rd_stream: reads len bytes from any byte address and presents them
//   in order, up to 8 per cycle (avail_o bytes in data_o, consumer takes take_i).
// mlkem_cop_wr_stream: accepts len bytes in order, up to 8 per cycle (space_o),
//   and writes them to any byte address with byte strobes.
//
// Both use one INCR burst at a time on a 64-bit AXI port, at most 16 beats per
// burst and never across a 4 KiB boundary. Only the AR/R (reader) or AW/W/B
// (writer) channels are driven; the parent merges the two request structs.
// Any response other than OKAY sets err_o (sticky until reset).

module mlkem_cop_rd_stream
  import mlkem_cop_pkg::*;
#(
    parameter type axi_req_t  = logic,
    parameter type axi_resp_t = logic
) (
    input  logic        clk_i,
    input  logic        rst_ni,
    input  logic        start_i,
    input  logic [63:0] addr_i,
    input  logic [23:0] len_i,
    output logic [4:0]  avail_o,  // buffered bytes, 0..16
    output logic [63:0] data_o,   // the oldest 8 buffered bytes
    input  logic [3:0]  take_i,   // bytes consumed this cycle (<= avail_o, <= 8)
    output logic        busy_o,   // bytes still to deliver
    output logic        err_o,
    output axi_req_t    axi_req_o,
    input  axi_resp_t   axi_resp_i
);

  typedef enum logic [1:0] {IDLE, ADDR, DATA} state_e;

  state_e state_q, state_d;
  logic [63:0] addr_q, addr_d;
  logic [23:0] beats_q, beats_d;     // beats not yet requested
  logic [2:0] skip_q, skip_d;        // leading bytes of the first beat to drop
  logic [23:0] left_q, left_d;       // bytes still to receive into the buffer
  logic [23:0] out_q, out_d;         // bytes not yet consumed
  logic [127:0] buf_q, buf_d;
  logic [4:0] cnt_q, cnt_d;
  logic err_q, err_d;
  logic [7:0] blen;
  logic [3:0] app_n;
  logic [63:0] app_bits;
  logic [4:0] kept;

  assign blen    = mlkem_cop_burst_len(addr_q, beats_q);
  assign avail_o = cnt_q;
  assign data_o  = buf_q[63:0];
  assign busy_o  = (out_q != '0);
  assign err_o   = err_q;

  always_comb begin
    state_d  = state_q;
    addr_d   = addr_q;
    beats_d  = beats_q;
    skip_d   = skip_q;
    left_d   = left_q;
    out_d    = out_q - 24'(take_i);
    err_d    = err_q;
    app_n    = '0;
    app_bits = '0;

    axi_req_o          = '0;
    axi_req_o.ar.addr  = addr_q;
    axi_req_o.ar.len   = blen - 1'b1;
    axi_req_o.ar.size  = 3'd3;
    axi_req_o.ar.burst = axi_pkg::BURST_INCR;
    axi_req_o.ar.cache = 4'b0010;
    axi_req_o.ar_valid = (state_q == ADDR);
    axi_req_o.r_ready  = (state_q == DATA) && (cnt_q <= 5'd8);

    if (axi_req_o.ar_valid && axi_resp_i.ar_ready) begin
      addr_d  = addr_q + 64'({blen, 3'b000});
      beats_d = beats_q - 24'(blen);
      state_d = DATA;
    end

    if (axi_req_o.r_ready && axi_resp_i.r_valid) begin
      app_bits = axi_resp_i.r.data >> {skip_q, 3'b000};
      app_n    = (24'(4'd8 - 4'(skip_q)) < left_q) ? (4'd8 - 4'(skip_q)) : 4'(left_q);
      left_d   = left_q - 24'(app_n);
      skip_d   = '0;
      if (axi_resp_i.r.resp != axi_pkg::RESP_OKAY) err_d = 1'b1;
      if (axi_resp_i.r.last) state_d = (beats_q == '0) ? IDLE : ADDR;
    end

    kept  = cnt_q - 5'(take_i);
    buf_d = (buf_q >> {take_i, 3'b000}) | (128'(app_bits) << {kept, 3'b000});
    cnt_d = kept + 5'(app_n);

    if (start_i) begin
      addr_d  = {addr_i[63:3], 3'b000};
      skip_d  = addr_i[2:0];
      beats_d = (24'(addr_i[2:0]) + len_i + 24'd7) >> 3;
      left_d  = len_i;
      out_d   = len_i;
      buf_d   = '0;
      cnt_d   = '0;
      state_d = (len_i == '0) ? IDLE : ADDR;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= IDLE;
      addr_q  <= '0;
      beats_q <= '0;
      skip_q  <= '0;
      left_q  <= '0;
      out_q   <= '0;
      buf_q   <= '0;
      cnt_q   <= '0;
      err_q   <= 1'b0;
    end else begin
      state_q <= state_d;
      addr_q  <= addr_d;
      beats_q <= beats_d;
      skip_q  <= skip_d;
      left_q  <= left_d;
      out_q   <= out_d;
      buf_q   <= buf_d;
      cnt_q   <= cnt_d;
      err_q   <= err_d;
    end
  end

endmodule


module mlkem_cop_wr_stream
  import mlkem_cop_pkg::*;
#(
    parameter type axi_req_t  = logic,
    parameter type axi_resp_t = logic
) (
    input  logic        clk_i,
    input  logic        rst_ni,
    input  logic        start_i,
    input  logic [63:0] addr_i,
    input  logic [23:0] len_i,
    output logic [3:0]  space_o,   // bytes that may be put this cycle, 0..8
    input  logic [63:0] put_data_i,
    input  logic [3:0]  put_n_i,   // bytes put this cycle (<= space_o)
    output logic        busy_o,    // until every write response has arrived
    output logic        err_o,
    output axi_req_t    axi_req_o,
    input  axi_resp_t   axi_resp_i
);

  typedef enum logic [1:0] {IDLE, ADDR, DATA, FINISH} state_e;

  state_e state_q, state_d;
  logic [63:0] addr_q, addr_d;
  logic [23:0] beats_q, beats_d;    // beats not yet covered by an AW
  logic [4:0] blen_q, blen_d, bcnt_q, bcnt_d;
  logic [23:0] in_q, in_d;          // bytes still to be put
  logic [23:0] base_q, base_d;      // byte index (from the aligned start) of the next beat
  logic [23:0] end_q, end_d;        // offset + len
  logic [2:0] off_q, off_d;         // byte offset of the start address
  logic [3:0] bpend_q, bpend_d;
  logic [127:0] buf_q, buf_d;
  logic [4:0] cnt_q, cnt_d;         // buffered bytes, including leading filler
  logic err_q, err_d;
  logic [7:0] blen;
  logic [4:0] kept, con_n;
  logic [63:0] put_mask;             // the put_n_i valid bytes of put_data_i
  logic aw_fire, w_fire;

  assign blen   = mlkem_cop_burst_len(addr_q, beats_q);
  assign busy_o = (state_q != IDLE);
  assign err_o  = err_q;
  assign space_o = (state_q != IDLE && in_q != '0 && cnt_q <= 5'd8) ?
                   ((in_q < 24'd8) ? 4'(in_q) : 4'd8) : 4'd0;

  always_comb begin
    state_d = state_q;
    addr_d  = addr_q;
    beats_d = beats_q;
    blen_d  = blen_q;
    bcnt_d  = bcnt_q;
    in_d    = in_q - 24'(put_n_i);
    base_d  = base_q;
    end_d   = end_q;
    off_d   = off_q;
    err_d   = err_q;
    con_n   = '0;

    axi_req_o          = '0;
    axi_req_o.aw.addr  = addr_q;
    axi_req_o.aw.len   = blen - 1'b1;
    axi_req_o.aw.size  = 3'd3;
    axi_req_o.aw.burst = axi_pkg::BURST_INCR;
    axi_req_o.aw.cache = 4'b0010;
    axi_req_o.aw_valid = (state_q == ADDR);
    axi_req_o.w.data   = buf_q[63:0];
    axi_req_o.w.last   = (bcnt_q == blen_q - 1'b1);
    axi_req_o.b_ready  = 1'b1;
    // Byte b of this beat is written if it lies in [off, off + len).
    for (int b = 0; b < 8; b++)
      axi_req_o.w.strb[b] = ((base_q + 24'(b)) >= 24'(off_q)) && ((base_q + 24'(b)) < end_q);
    // A beat is ready when 8 bytes are buffered, or when the last bytes are in.
    axi_req_o.w_valid  = (state_q == DATA) && ((cnt_q >= 5'd8) || (in_q == '0 && cnt_q != '0));

    aw_fire = axi_req_o.aw_valid && axi_resp_i.aw_ready;
    w_fire  = axi_req_o.w_valid && axi_resp_i.w_ready;

    if (aw_fire) begin
      addr_d  = addr_q + 64'({blen, 3'b000});
      beats_d = beats_q - 24'(blen);
      blen_d  = 5'(blen);
      bcnt_d  = '0;
      state_d = DATA;
    end
    if (w_fire) begin
      con_n  = (cnt_q >= 5'd8) ? 5'd8 : cnt_q;
      bcnt_d = bcnt_q + 1'b1;
      base_d = base_q + 24'd8;
      if (axi_req_o.w.last) state_d = (beats_q == '0) ? FINISH : ADDR;
    end

    bpend_d = bpend_q + 4'(aw_fire) - 4'(axi_resp_i.b_valid && busy_o);
    if (axi_resp_i.b_valid && busy_o && axi_resp_i.b.resp != axi_pkg::RESP_OKAY) err_d = 1'b1;
    if (state_q == FINISH && bpend_d == '0) state_d = IDLE;

    kept  = cnt_q - con_n;
    put_mask = (put_n_i >= 4'd8) ? '1 : ((64'd1 << {put_n_i, 3'b000}) - 64'd1);
    buf_d = (buf_q >> {con_n, 3'b000}) | (128'(put_data_i & put_mask) << {kept, 3'b000});
    cnt_d = kept + 5'(put_n_i);

    if (start_i) begin
      addr_d  = {addr_i[63:3], 3'b000};
      off_d   = addr_i[2:0];
      beats_d = (24'(addr_i[2:0]) + len_i + 24'd7) >> 3;
      in_d    = len_i;
      base_d  = '0;
      end_d   = 24'(addr_i[2:0]) + len_i;
      bpend_d = '0;
      buf_d   = '0;
      cnt_d   = 5'(addr_i[2:0]);  // filler bytes in front of the first data byte
      state_d = (len_i == '0) ? IDLE : ADDR;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= IDLE;
      addr_q  <= '0;
      beats_q <= '0;
      blen_q  <= '0;
      bcnt_q  <= '0;
      in_q    <= '0;
      base_q  <= '0;
      end_q   <= '0;
      off_q   <= '0;
      bpend_q <= '0;
      buf_q   <= '0;
      cnt_q   <= '0;
      err_q   <= 1'b0;
    end else begin
      state_q <= state_d;
      addr_q  <= addr_d;
      beats_q <= beats_d;
      blen_q  <= blen_d;
      bcnt_q  <= bcnt_d;
      in_q    <= in_d;
      base_q  <= base_d;
      end_q   <= end_d;
      off_q   <= off_d;
      bpend_q <= bpend_d;
      buf_q   <= buf_d;
      cnt_q   <= cnt_d;
      err_q   <= err_d;
    end
  end

endmodule
