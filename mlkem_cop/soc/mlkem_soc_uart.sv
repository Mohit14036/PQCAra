// Transmit-only UART of the ML-KEM SoC, at the address and register layout
// that sw/apps/uart_print.h uses (16550 registers, 4 bytes apart):
//   offset 0x00  THR  write: byte to send (ignored while a byte is being sent;
//                     the software waits for THRE first)
//   offset 0x14  LSR  read: bit 5 THRE and bit 6 TEMT, both 1 when idle
// Other registers read as LSR and ignore writes. 8 data bits, no parity, one
// stop bit; bit time = ClkDiv clock cycles (25 MHz / 217 = 115200 baud).
// The memory-side port is that of axi2mem: one cycle read latency.
//
// In simulation every byte written to THR is also printed with $write, so the
// SoC testbench shows the program output without decoding the serial line.

module mlkem_soc_uart #(
    parameter int unsigned ClkDiv = 217
) (
    input  logic        clk_i,
    input  logic        rst_ni,
    input  logic        req_i,
    input  logic        we_i,
    input  logic [11:0] addr_i,    // byte offset in the UART region
    input  logic [63:0] wdata_i,
    input  logic [7:0]  be_i,
    output logic [63:0] rdata_o,
    output logic        tx_o
);
  logic [9:0]  shift_q;            // stop bit, 8 data bits, start bit (LSB first)
  logic [3:0]  bits_q;             // bits still to send
  logic [$clog2(ClkDiv)-1:0] div_q;
  logic        busy;
  logic [31:0] lsr;

  assign busy = (bits_q != '0);
  assign lsr  = {25'b0, !busy, !busy, 5'b0};
  assign tx_o = busy ? shift_q[0] : 1'b1;

  logic thr_wr;
  assign thr_wr = req_i && we_i && (addr_i[11:3] == '0) && be_i[0];

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      shift_q <= '1;
      bits_q  <= '0;
      div_q   <= '0;
      rdata_o <= '0;
    end else begin
      if (req_i) rdata_o <= {lsr, lsr};
      if (busy) begin
        if (div_q == ClkDiv - 1) begin
          div_q   <= '0;
          shift_q <= {1'b1, shift_q[9:1]};
          bits_q  <= bits_q - 1'b1;
        end else begin
          div_q <= div_q + 1'b1;
        end
      end else if (thr_wr) begin
        shift_q <= {1'b1, wdata_i[7:0], 1'b0};
        bits_q  <= 4'd10;
        div_q   <= '0;
      end
    end
  end

`ifndef SYNTHESIS
  always_ff @(posedge clk_i) begin
    if (thr_wr && !busy) begin
      $write("%c", wdata_i[7:0]);
      $fflush();
    end
  end
`endif
endmodule
