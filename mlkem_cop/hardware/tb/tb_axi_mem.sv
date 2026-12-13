// Behavioural AXI4 slave for unit testbenches. Memory lives in the C++ driver
// (DPI tb_mem_read / tb_mem_write, 8-byte words). One read and one write burst
// at a time; INCR bursts only. A pseudo-random stall pattern on the ready and
// valid signals exercises back-pressure in the master.
module tb_axi_mem #(
    parameter type axi_req_t  = logic,
    parameter type axi_resp_t = logic
) (
    input  logic      clk_i,
    input  logic      rst_ni,
    input  logic      stall_i,     // 1: insert pseudo-random wait cycles
    input  axi_req_t  axi_req_i,
    output axi_resp_t axi_resp_o
);
  import "DPI-C" function longint unsigned tb_mem_read(input longint unsigned addr);
  import "DPI-C" function void tb_mem_write(input longint unsigned addr, input longint unsigned data,
                                            input byte unsigned strb);

  logic        r_act_q, w_act_q, b_pend_q;
  logic [63:0] r_addr_q, w_addr_q;
  logic [7:0]  r_left_q;
  logic [3:0]  r_id_q, w_id_q;
  logic [15:0] lfsr_q;
  logic        go;

  assign go = !stall_i || lfsr_q[0] || lfsr_q[3];

  always_comb begin
    axi_resp_o          = '0;
    axi_resp_o.ar_ready = !r_act_q && go;
    axi_resp_o.r_valid  = r_act_q && go;
    axi_resp_o.r.data   = tb_mem_read(r_addr_q & ~64'd7);
    axi_resp_o.r.id     = r_id_q;
    axi_resp_o.r.last   = (r_left_q == 8'd0);
    axi_resp_o.r.resp   = axi_pkg::RESP_OKAY;
    axi_resp_o.aw_ready = !w_act_q && !b_pend_q && go;
    axi_resp_o.w_ready  = w_act_q && go;
    axi_resp_o.b_valid  = b_pend_q;
    axi_resp_o.b.id     = w_id_q;
    axi_resp_o.b.resp   = axi_pkg::RESP_OKAY;
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      r_act_q <= 1'b0; w_act_q <= 1'b0; b_pend_q <= 1'b0;
      r_addr_q <= '0; w_addr_q <= '0; r_left_q <= '0; r_id_q <= '0; w_id_q <= '0;
      lfsr_q <= 16'hACE1;
    end else begin
      lfsr_q <= {lfsr_q[14:0], lfsr_q[15] ^ lfsr_q[13] ^ lfsr_q[12] ^ lfsr_q[10]};
      if (axi_req_i.ar_valid && axi_resp_o.ar_ready) begin
        r_act_q  <= 1'b1;
        r_addr_q <= 64'(axi_req_i.ar.addr);
        r_left_q <= axi_req_i.ar.len;
        r_id_q   <= 4'(axi_req_i.ar.id);
      end else if (axi_resp_o.r_valid && axi_req_i.r_ready) begin
        r_addr_q <= (r_addr_q & ~64'd7) + 64'd8;
        r_left_q <= r_left_q - 8'd1;
        if (r_left_q == 8'd0) r_act_q <= 1'b0;
      end
      if (axi_req_i.aw_valid && axi_resp_o.aw_ready) begin
        w_act_q  <= 1'b1;
        w_addr_q <= 64'(axi_req_i.aw.addr);
        w_id_q   <= 4'(axi_req_i.aw.id);
      end else if (axi_req_i.w_valid && axi_resp_o.w_ready) begin
        tb_mem_write(w_addr_q & ~64'd7, axi_req_i.w.data, axi_req_i.w.strb);
        w_addr_q <= (w_addr_q & ~64'd7) + 64'd8;
        if (axi_req_i.w.last) begin
          w_act_q  <= 1'b0;
          b_pend_q <= 1'b1;
        end
      end
      if (b_pend_q && axi_req_i.b_ready) b_pend_q <= 1'b0;
    end
  end
endmodule
