// tb_ara_vivado.sv -- whole-system testbench for the Vivado simulator (xsim).
//
// Runs the ML-KEM-768 program on the complete system: CVA6 + Ara (2 lanes,
// VLEN = 16384) with the PQC unit in every lane, AXI crossbar, L2 memory and
// UART. It is ara_tb.sv without the C (DPI) ELF loader: the program is given
// as a memory image (elf2mem.py) and written into the L2 memory before the
// processor leaves reset. Everything the program prints over the UART appears
// in the Tcl console / simulate.log: the inputs (d, z, m), the outputs
// (pk, sk, ct, ss), the comparison with the NIST KAT and the cycle counts.
//
// Plusargs: +MEM=<file>  program image (default mlkem_kat0.mem)
`timescale 1ns/1ps

module tb_ara_vivado;
  localparam int unsigned NrLanes          = 2;
  localparam int unsigned VLEN             = 16384;
  localparam int unsigned AxiAddrWidth     = 64;
  localparam int unsigned AxiWideDataWidth = 64 * NrLanes / 2;
  localparam time         ClockPeriod      = 1ns;

  // ---------------------------------------------------------------- clock and reset
  logic clk = 1'b0;
  logic rst_n = 1'b0;
  initial begin
    // a few clock edges with reset low (synchronous reset of the memories)
    repeat (10) #(ClockPeriod / 2) clk = ~clk;
    clk = 1'b0;
    repeat (5) #(ClockPeriod);
    rst_n = 1'b1;
    repeat (5) #(ClockPeriod);
    forever #(ClockPeriod / 2) clk = ~clk;
  end

  // ---------------------------------------------------------------- system
  logic [63:0] exit_code;
  ara_testharness #(
    .NrLanes     (NrLanes         ),
    .VLEN        (VLEN            ),
    .AxiAddrWidth(AxiAddrWidth    ),
    .AxiDataWidth(AxiWideDataWidth),
    .AxiRespDelay(200             )
  ) dut (
    .clk_i (clk      ),
    .rst_ni(rst_n    ),
    .exit_o(exit_code)
  );

  // ---------------------------------------------------------------- program load
  // Each line of the image: <word index> <64-bit word>, both hex.
  initial begin : load_program
    string mem_file;
    int fd, n, words;
    logic [63:0] idx, val;
    if (!$value$plusargs("MEM=%s", mem_file)) mem_file = "mlkem_kat0.mem";
    // tc_sram fills itself with zeros at time 0; write the program after that
    #(2 * ClockPeriod);
    fd = $fopen(mem_file, "r");
    if (fd == 0) begin
      $display("ERROR: cannot open program image %s", mem_file);
      $finish;
    end
    words = 0;
    while (!$feof(fd)) begin
      n = $fscanf(fd, "%h %h\n", idx, val);
      if (n == 2) begin
        dut.i_ara_soc.i_dram.init_val[idx] = val;
        words++;
      end
    end
    $fclose(fd);
    $display("[tb] loaded %0d words of %s into L2", words, mem_file);
  end

  // ---------------------------------------------------------------- progress
  longint unsigned cycles = 0;
  always @(posedge clk) begin
    cycles <= cycles + 1;
    if (cycles != 0 && cycles % 200000 == 0)
      $display("[tb] %0d cycles simulated", cycles);
  end

  // ---------------------------------------------------------------- end of program
  always @(posedge clk) begin
    if (exit_code[0]) begin
      if (exit_code >> 1)
        $display("[tb] program finished with error code %0d after %0d cycles", exit_code >> 1, cycles);
      else
        $display("[tb] program finished successfully after %0d cycles", cycles);
      $finish;
    end
  end
endmodule
