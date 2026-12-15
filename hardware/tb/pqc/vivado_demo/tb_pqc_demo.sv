// tb_pqc_demo.sv -- input / output demonstration of PQC unit blocks for the
// Vivado simulator (also runs in Icarus Verilog).
//
// Three tests, each prints the input it applies, the output the hardware
// produces, the expected output and PASS / FAIL, and leaves the signals in
// the waveform window:
//   1. SHA3-256("abc")  -- keccak_sponge, expected value from NIST FIPS 202 examples
//   2. SHA3-512("abc")  -- keccak_sponge, expected value from NIST FIPS 202 examples
//   3. NTT of a 256-coefficient polynomial -- ntt_fwd, expected output from
//      the Kyber reference ntt() (gen_ntt_vectors.py writes the .mem files)
`timescale 1ns/1ps

module tb_pqc_demo;
  // 100 MHz clock and reset
  logic clk = 1'b0, rst_n = 1'b0;
  always #5 clk = ~clk;

  // ---------------------------------------------------------------- SHA3-256
  localparam [23:0] MSG_ABC = {8'h63, 8'h62, 8'h61};   // byte 0 = 'a' in bits [7:0]
  logic         sha256_start = 1'b0;
  logic [255:0] sha256_out;
  logic         sha256_done;
  keccak_sponge #(.RATE_BYTES(136), .IN_LEN(3), .OUT_LEN(32), .PAD_BYTE(8'h06)) u_sha3_256 (
      .clk(clk), .rst_n(rst_n), .start_i(sha256_start),
      .in_bytes(MSG_ABC), .out_bytes(sha256_out), .done(sha256_done));

  // ---------------------------------------------------------------- SHA3-512
  logic         sha512_start = 1'b0;
  logic [511:0] sha512_out;
  logic         sha512_done;
  keccak_sponge #(.RATE_BYTES(72), .IN_LEN(3), .OUT_LEN(64), .PAD_BYTE(8'h06)) u_sha3_512 (
      .clk(clk), .rst_n(rst_n), .start_i(sha512_start),
      .in_bytes(MSG_ABC), .out_bytes(sha512_out), .done(sha512_done));

  // ---------------------------------------------------------------- NTT
  logic          ntt_start = 1'b0;
  logic [4095:0] ntt_in, ntt_out;
  logic          ntt_done;
  ntt_fwd u_ntt (.clk(clk), .rst_n(rst_n), .start_i(ntt_start),
                 .coeffs_in(ntt_in), .coeffs_out(ntt_out), .done(ntt_done));

  logic [15:0] ntt_in_mem  [0:255];
  logic [15:0] ntt_exp_mem [0:255];
  // First coefficients as separate signals, so they are easy to read in the waveform
  wire signed [15:0] ntt_in_c0  = ntt_in[15:0],    ntt_in_c1  = ntt_in[31:16];
  wire signed [15:0] ntt_out_c0 = ntt_out[15:0],   ntt_out_c1 = ntt_out[31:16];

  // Expected digests, written in the usual byte order (first byte on the left)
  localparam [255:0] SHA256_ABC =
    256'h3a985da74fe225b2045c172d6bd390bd855f086e3e9d525b46bfe24511431532;
  localparam [511:0] SHA512_ABC =
    512'hb751850b1a57168a5693cd924b6b096e08f621827444f70d884f5d0240d2712e10e116e9192af3c91a7ec57647e3934057340b4cf408d5a56592f8274eec53f0;

  // Hardware outputs keep byte 0 in bits [7:0]; reverse the bytes for printing
  function automatic [255:0] rev32(input [255:0] x);
    for (int i = 0; i < 32; i++) rev32[8*(31-i) +: 8] = x[8*i +: 8];
  endfunction
  function automatic [511:0] rev64(input [511:0] x);
    for (int i = 0; i < 64; i++) rev64[8*(63-i) +: 8] = x[8*i +: 8];
  endfunction

  int errors = 0;
  int t0;
  int bad;

  initial begin
    $readmemh("ntt_in.mem", ntt_in_mem);
    $readmemh("ntt_expected.mem", ntt_exp_mem);
    for (int i = 0; i < 256; i++) ntt_in[16*i +: 16] = ntt_in_mem[i];

    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    repeat (2) @(posedge clk);

    // ---- Test 1: SHA3-256("abc")
    $display("\n=== Test 1: SHA3-256 ===");
    $display("input    : \"abc\"  (3 bytes: 61 62 63)");
    t0 = $time;
    @(negedge clk) sha256_start = 1'b1;
    @(negedge clk) sha256_start = 1'b0;
    wait (sha256_done);
    $display("output   : %h", rev32(sha256_out));
    $display("expected : %h", SHA256_ABC);
    $display("cycles   : %0d", ($time - t0) / 10);
    if (rev32(sha256_out) === SHA256_ABC) $display("result   : PASS");
    else begin $display("result   : FAIL"); errors++; end

    // ---- Test 2: SHA3-512("abc")
    repeat (5) @(posedge clk);
    $display("\n=== Test 2: SHA3-512 ===");
    $display("input    : \"abc\"");
    t0 = $time;
    @(negedge clk) sha512_start = 1'b1;
    @(negedge clk) sha512_start = 1'b0;
    wait (sha512_done);
    $display("output   : %h", rev64(sha512_out));
    $display("expected : %h", SHA512_ABC);
    $display("cycles   : %0d", ($time - t0) / 10);
    if (rev64(sha512_out) === SHA512_ABC) $display("result   : PASS");
    else begin $display("result   : FAIL"); errors++; end

    // ---- Test 3: NTT
    repeat (5) @(posedge clk);
    $display("\n=== Test 3: forward NTT (256 coefficients, q = 3329) ===");
    $display("input    r[0..7] : %0d %0d %0d %0d %0d %0d %0d %0d",
             $signed(ntt_in_mem[0]), $signed(ntt_in_mem[1]), $signed(ntt_in_mem[2]), $signed(ntt_in_mem[3]),
             $signed(ntt_in_mem[4]), $signed(ntt_in_mem[5]), $signed(ntt_in_mem[6]), $signed(ntt_in_mem[7]));
    t0 = $time;
    @(negedge clk) ntt_start = 1'b1;
    @(negedge clk) ntt_start = 1'b0;
    wait (ntt_done);
    @(posedge clk);
    $display("output   r[0..7] : %0d %0d %0d %0d %0d %0d %0d %0d",
             $signed(ntt_out[15:0]),  $signed(ntt_out[31:16]),  $signed(ntt_out[47:32]),  $signed(ntt_out[63:48]),
             $signed(ntt_out[79:64]), $signed(ntt_out[95:80]),  $signed(ntt_out[111:96]), $signed(ntt_out[127:112]));
    $display("expected r[0..7] : %0d %0d %0d %0d %0d %0d %0d %0d",
             $signed(ntt_exp_mem[0]), $signed(ntt_exp_mem[1]), $signed(ntt_exp_mem[2]), $signed(ntt_exp_mem[3]),
             $signed(ntt_exp_mem[4]), $signed(ntt_exp_mem[5]), $signed(ntt_exp_mem[6]), $signed(ntt_exp_mem[7]));
    $display("cycles   : %0d", ($time - t0) / 10);
    begin
      bad = 0;
      for (int i = 0; i < 256; i++)
        if (ntt_out[16*i +: 16] !== ntt_exp_mem[i]) bad++;
      if (bad == 0) $display("result   : PASS (all 256 coefficients match)");
      else begin $display("result   : FAIL (%0d of 256 coefficients differ)", bad); errors++; end
    end

    $display("\n=== %s: %0d test(s) failed ===\n", errors ? "FAILED" : "ALL TESTS PASSED", errors);
    $finish;
  end
endmodule
