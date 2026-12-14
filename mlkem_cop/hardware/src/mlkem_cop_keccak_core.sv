// Keccak-f[1600] sponge core of the ML-KEM co-processor.
//
// RoundsPerCycle rounds per cycle: 1 (24 cycles per permutation) or 2 (12 cycles,
// twice the round logic and a longer path). The sponge follows the C
// reference (kec_absorb / kec_finalize / kec_squeeze) exactly:
//   - absorbing XORs bytes into the state at byte position pos; when pos
//     reaches the rate the permutation runs at once and pos returns to 0;
//   - the first squeeze request pads (domain byte ds at pos, 0x80 at rate-1)
//     and permutes;
//   - squeezing outputs bytes from pos and permutes lazily when pos == rate.
//
// Byte interfaces move up to 8 bytes per cycle and never cross a 64-bit lane:
//   in : the producer offers in_n_i bytes (1..in_max_o) in in_data_i[8n-1:0];
//   out: the consumer sees out_n_o bytes in out_data_o and takes out_take_i.
// Lane i of the state is s[i] in the C code (x + 5y), little-endian bytes.

module mlkem_cop_keccak_core #(
    parameter int unsigned RoundsPerCycle = 2
) (
    input  logic        clk_i,
    input  logic        rst_ni,
    // KINIT: 0 SHA3-256, 1 SHA3-512, 2 SHAKE128, 3 SHAKE256
    input  logic        init_i,
    input  logic [1:0]  mode_i,
    // absorb
    input  logic        in_valid_i,
    input  logic [63:0] in_data_i,
    input  logic [3:0]  in_n_i,
    output logic [3:0]  in_max_o,
    // squeeze
    input  logic        out_req_i,
    output logic [63:0] out_data_o,
    output logic [3:0]  out_n_o,
    input  logic [3:0]  out_take_i,
    // a permutation is running
    output logic        busy_o
);

  typedef logic [24:0][63:0] state_t;

  localparam logic [23:0][63:0] RC = {
    64'h8000000080008008, 64'h0000000080000001, 64'h8000000000008080, 64'h8000000080008081,
    64'h800000008000000a, 64'h000000000000800a, 64'h8000000000000080, 64'h8000000000008002,
    64'h8000000000008003, 64'h8000000000008089, 64'h800000000000008b, 64'h000000008000808b,
    64'h000000008000000a, 64'h0000000080008009, 64'h0000000000000088, 64'h000000000000008a,
    64'h8000000000008009, 64'h8000000080008081, 64'h0000000080000001, 64'h000000000000808b,
    64'h8000000080008000, 64'h800000000000808a, 64'h0000000000008082, 64'h0000000000000001
  };

  // Rotation offsets r[x][y], indexed [5*x + y].
  localparam int ROT[25] = '{
    0, 36, 3, 41, 18,   // x = 0
    1, 44, 10, 45, 2,   // x = 1
    62, 6, 43, 15, 61,  // x = 2
    28, 55, 25, 21, 56, // x = 3
    27, 20, 39, 8, 14   // x = 4
  };

  function automatic logic [63:0] rotl(logic [63:0] v, int n);
    return (n == 0) ? v : ((v << n) | (v >> (64 - n)));
  endfunction

  // One Keccak-f[1600] round: theta, rho, pi, chi, iota.
  function automatic state_t keccak_round(state_t a, logic [63:0] rc);
    logic [4:0][63:0] c, d;
    state_t b, r;
    for (int x = 0; x < 5; x++) c[x] = a[x] ^ a[x+5] ^ a[x+10] ^ a[x+15] ^ a[x+20];
    for (int x = 0; x < 5; x++) d[x] = c[(x+4)%5] ^ rotl(c[(x+1)%5], 1);
    for (int x = 0; x < 5; x++)
      for (int y = 0; y < 5; y++)
        // pi: B[y][2x+3y] = rot(A[x][y] ^ D[x], r[x][y])
        b[y + 5*((2*x + 3*y) % 5)] = rotl(a[x + 5*y] ^ d[x], ROT[5*x + y]);
    for (int x = 0; x < 5; x++)
      for (int y = 0; y < 5; y++)
        r[x + 5*y] = b[x + 5*y] ^ (~b[(x+1)%5 + 5*y] & b[(x+2)%5 + 5*y]);
    r[0] = r[0] ^ rc;
    return r;
  endfunction

  state_t st_q, st_d;
  logic [7:0] rate_q, rate_d, ds_q, ds_d, pos_q, pos_d;
  logic sq_q, sq_d;      // squeezing phase (padding done)
  logic perm_q, perm_d;  // permutation running
  logic [4:0] rnd_q, rnd_d;

  logic [4:0] lane;
  logic [5:0] shift;
  assign lane  = pos_q[7:3];
  assign shift = {pos_q[2:0], 3'b000};

  assign busy_o     = perm_q;
  assign in_max_o   = (!perm_q && !sq_q) ? (4'd8 - 4'(pos_q[2:0])) : 4'd0;
  assign out_n_o    = (!perm_q && sq_q && pos_q != rate_q) ? (4'd8 - 4'(pos_q[2:0])) : 4'd0;
  assign out_data_o = st_q[lane] >> shift;

  always_comb begin
    logic [63:0] in_mask;
    logic [7:0] last;
    st_d   = st_q;
    rate_d = rate_q;
    ds_d   = ds_q;
    pos_d  = pos_q;
    sq_d   = sq_q;
    perm_d = perm_q;
    rnd_d  = rnd_q;
    in_mask = (in_n_i >= 4'd8) ? '1 : ((64'd1 << {in_n_i, 3'b000}) - 1);
    last    = rate_q - 1'b1;

    if (init_i) begin
      st_d   = '0;
      pos_d  = '0;
      sq_d   = 1'b0;
      perm_d = 1'b0;
      unique case (mode_i)
        2'd0: begin rate_d = 8'd136; ds_d = 8'h06; end  // SHA3-256
        2'd1: begin rate_d = 8'd72;  ds_d = 8'h06; end  // SHA3-512
        2'd2: begin rate_d = 8'd168; ds_d = 8'h1f; end  // SHAKE128
        default: begin rate_d = 8'd136; ds_d = 8'h1f; end  // SHAKE256
      endcase
    end else if (perm_q) begin
      st_d = keccak_round(st_q, RC[rnd_q]);
      if (RoundsPerCycle == 2) st_d = keccak_round(st_d, RC[rnd_q + 1'b1]);
      rnd_d = rnd_q + 5'(RoundsPerCycle);
      if (rnd_q == 5'(24 - RoundsPerCycle)) perm_d = 1'b0;
    end else if (in_valid_i && in_n_i != '0 && !sq_q) begin
      st_d[lane] = st_q[lane] ^ ((in_data_i & in_mask) << shift);
      pos_d = pos_q + 8'(in_n_i);
      if (pos_d == rate_q) begin
        pos_d  = '0;
        perm_d = 1'b1;
        rnd_d  = '0;
      end
    end else if (out_req_i) begin
      if (!sq_q) begin
        // pad: domain byte at pos, 0x80 at rate-1, then permute
        st_d[lane] = st_d[lane] ^ (64'(ds_q) << shift);
        st_d[last[7:3]] = st_d[last[7:3]] ^ (64'h80 << {last[2:0], 3'b000});
        sq_d   = 1'b1;
        pos_d  = '0;
        perm_d = 1'b1;
        rnd_d  = '0;
      end else if (pos_q == rate_q) begin
        pos_d  = '0;
        perm_d = 1'b1;
        rnd_d  = '0;
      end else begin
        pos_d = pos_q + 8'(out_take_i);
      end
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      st_q   <= '0;
      rate_q <= 8'd136;
      ds_q   <= 8'h06;
      pos_q  <= '0;
      sq_q   <= 1'b0;
      perm_q <= 1'b0;
      rnd_q  <= '0;
    end else begin
      st_q   <= st_d;
      rate_q <= rate_d;
      ds_q   <= ds_d;
      pos_q  <= pos_d;
      sq_q   <= sq_d;
      perm_q <= perm_d;
      rnd_q  <= rnd_d;
    end
  end

endmodule
