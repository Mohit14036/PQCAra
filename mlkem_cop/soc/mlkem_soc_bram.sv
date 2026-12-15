// On-chip main memory of the ML-KEM SoC: one 64-bit word per address, byte
// write enables, one cycle read latency (the timing of the test harness SRAM
// behind axi2mem). Written in the template Vivado maps to block RAM with byte
// writes (RAMB36: 64 tiles for 256 KiB).
//
// InitFile: $readmemh image of the program, one 64-bit word per line, word 0
// at the memory base (made by soc/elf2hex.py). Empty: no initial contents.

module mlkem_soc_bram #(
    parameter int unsigned Words    = 32768,
    parameter string       InitFile = ""
) (
    input  logic                     clk_i,
    input  logic                     req_i,
    input  logic                     we_i,
    input  logic [$clog2(Words)-1:0] addr_i,   // word address
    input  logic [63:0]              wdata_i,
    input  logic [7:0]               be_i,
    output logic [63:0]              rdata_o
);
  (* ram_style = "block" *) logic [63:0] mem[Words];

  initial begin
`ifndef SYNTHESIS
    // Simulation: +MEM_INIT=<file> loads another program without rebuilding.
    string f;
    if ($value$plusargs("MEM_INIT=%s", f)) $readmemh(f, mem);
    else
`endif
    if (InitFile != "") $readmemh(InitFile, mem);
  end

  always_ff @(posedge clk_i) begin
    if (req_i) begin
      if (we_i) begin
        for (int b = 0; b < 8; b++) begin
          if (be_i[b]) mem[addr_i][8*b+:8] <= wdata_i[8*b+:8];
        end
      end
      rdata_o <= mem[addr_i];
    end
  end
endmodule
