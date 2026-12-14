// ML-KEM co-processor: shared constants, instruction encoding and descriptor layout.
//
// Instructions are R-type words in the RISC-V custom-0 major opcode (0x0B) with
// funct3 = 0. funct7 selects the operation. rs1 carries a memory address or a data
// value, rs2 carries a packed descriptor (slot numbers, parameters, lengths).

package mlkem_cop_pkg;

  // ---------------------------------------------------------------- arithmetic
  localparam int unsigned Q      = 3329;  // ML-KEM modulus
  localparam int unsigned N      = 256;   // coefficients per polynomial
  localparam int unsigned CoefW  = 12;    // bits per coefficient

  // ---------------------------------------------------------------- poly memory
  // 32 slots x 32 rows. A row is a vector of Lanes = 8 coefficients
  // {c[8r+7], ..., c[8r]} (coefficient 8r+l in bits 12l+11:12l), the unit every
  // memory port, the poly unit's lanes, the LSU and the samplers work on.
  localparam int unsigned Lanes     = 8;
  localparam int unsigned NrSlots   = 32;
  localparam int unsigned SlotW     = $clog2(NrSlots);
  localparam int unsigned RowsSlot  = N / Lanes;
  localparam int unsigned RowIdxW   = $clog2(RowsSlot);
  localparam int unsigned MemAddrW  = SlotW + RowIdxW;  // {slot, row}
  localparam int unsigned MemDataW  = Lanes * CoefW;

  typedef logic [CoefW-1:0]    coef_t;
  typedef logic [SlotW-1:0]    slot_t;
  typedef logic [RowIdxW-1:0]  row_t;
  typedef logic [MemAddrW-1:0] mem_addr_t;
  typedef logic [MemDataW-1:0] mem_data_t;
  // The memory has two banks. Row r lives in bank ^r (parity of its index), at
  // bank address {slot, r[4:1]}. Rows that differ in one bit, which is every
  // pair an NTT butterfly step reads, are always in different banks.
  localparam int unsigned BankAddrW = MemAddrW - 1;
  typedef logic [BankAddrW-1:0] bank_addr_t;

  function automatic logic row_bank(row_t r);
    return ^r;
  endfunction

  // Address of row r inside its bank, without the slot.
  function automatic logic [RowIdxW-2:0] bank_row(row_t r);
    return r[RowIdxW-1:1];
  endfunction

  // ---------------------------------------------------------------- Keccak
  // Keccak-f[1600] rounds per cycle in the sponge core: 1 or 2.
  localparam int unsigned KecRoundsPerCycle = 2;

  // ---------------------------------------------------------------- encoding
  localparam logic [6:0] OpcodeCustom0 = 7'b000_1011;

  typedef enum logic [6:0] {
    PSYNC    = 7'h00,  // rd <- status once every earlier instruction has finished
    PSTAT    = 7'h01,  // rd <- status / counters, without waiting (rs2 = selector)
    PLOAD    = 7'h02,  // dst <- ByteDecode_d(mem[rs1]), optional Decompress_d
    PSTORE   = 7'h03,  // mem[rs1] <- ByteEncode_d(sa), optional Compress_d
    KINIT    = 7'h04,  // reset sponge, mode n1: 0 SHA3-256, 1 SHA3-512, 2 SHAKE128, 3 SHAKE256
    KABSORB  = 7'h05,  // absorb len bytes from mem[rs1]
    KSQUEEZE = 7'h06,  // squeeze len bytes to mem[rs1]
    GENA     = 7'h07,  // dst = SampleNTT(SHAKE128(mem[rs1], 32 B || n0 || n1))
    NOISE    = 7'h08,  // dst = CBD_n1(SHAKE256(mem[rs1], 32 B || n0)), 64*n1 bytes
    NTT      = 7'h09,  // dst = NTT(dst)
    INTT     = 7'h0A,  // dst = NTT^-1(dst), including * 128^-1
    BASEMUL  = 7'h0B,  // dst = (acc ? dst : 0) + sa o sb
    PADD     = 7'h0C,  // dst = sa + sb mod q
    PSUB     = 7'h0D,  // dst = sa - sb mod q
    PZERO    = 7'h0E,  // dst = 0
    PWRC     = 7'h10,  // debug: slot dst, coefficient n0 <- rs1[11:0]
    PRDC     = 7'h11   // debug: rd <- slot sa, coefficient n0 (waits like PSYNC)
  } op_e;

  // Operations implemented in the current hardware. Anything else in custom-0 is
  // rejected, which CVA6 reports as an illegal-instruction exception.
  function automatic logic op_supported(logic [6:0] f7);
    case (op_e'(f7))
      PSYNC, PSTAT, PLOAD, PSTORE, KINIT, KABSORB, KSQUEEZE, GENA, NOISE,
      NTT, INTT, BASEMUL, PADD, PSUB, PZERO, PWRC, PRDC: return 1'b1;
      default:                                    return 1'b0;
    endcase
  endfunction

  // Operations that write rd. The CPU waits for their result, so they also act
  // as a barrier: the result is returned only after the queue has drained.
  function automatic logic op_writes_rd(logic [6:0] f7);
    return op_e'(f7) inside {PSYNC, PSTAT, PRDC};
  endfunction

  // Operations that never enter the work queue (answered by the front end).
  function automatic logic op_frontend_only(logic [6:0] f7);
    return op_e'(f7) inside {PSYNC, PSTAT};
  endfunction

  // ---------------------------------------------------------------- descriptor (rs2)
  typedef struct packed {
    logic [23:0] len;   // 63:40 byte length (Keccak)
    logic [7:0]  n1;    // 39:32 parameter: matrix index i, eta, Keccak mode
    logic [7:0]  n0;    // 31:24 parameter: nonce, matrix index j, coefficient index
    logic [2:0]  rsvd;  // 23:21
    logic        cmp;   // 20    (de)compress on load/store
    logic        acc;   // 19    accumulate into dst
    logic [3:0]  d;     // 18:15 bit width for pack/compress
    slot_t       sb;    // 14:10
    slot_t       sa;    //  9:5
    slot_t       dst;   //  4:0
  } desc_t;

  // ---------------------------------------------------------------- PSTAT selectors (rs2)
  localparam int unsigned StatStatus  = 0;  // {queue level, error, busy}
  localparam int unsigned StatBusyCyc = 1;  // cycles the executor was busy
  localparam int unsigned StatExecCnt = 2;  // instructions executed
  localparam int unsigned StatKillCnt = 3;  // queued instructions killed by CVA6 (never executed)

  // Status word layout.
  localparam int unsigned StBusy  = 0;
  localparam int unsigned StError = 1;
  localparam int unsigned StRange = 2;  // PLOAD d=12 saw a coefficient >= q; cleared when PSYNC answers
  localparam int unsigned StQLvl  = 8;  // 8-bit queue level at bit 8

  // ---------------------------------------------------------------- mod-q helpers
  // Reduce x < 3q to [0, q).
  function automatic coef_t red3q(logic [13:0] x);
    if (x >= 14'(2 * Q)) return coef_t'(x - 14'(2 * Q));
    if (x >= 14'(Q))     return coef_t'(x - 14'(Q));
    return coef_t'(x);
  endfunction

  // (a + b) mod q for a, b < 4096, as poly_add in the C reference.
  function automatic coef_t add_q(coef_t a, coef_t b);
    return red3q(14'(a) + 14'(b));
  endfunction

  // (a + q - b) mod q for a < 4096, b < q, as poly_sub in the C reference.
  function automatic coef_t sub_q(coef_t a, coef_t b);
    return red3q(14'(a) + 14'(Q) - 14'(b));
  endfunction

  // ---------------------------------------------------------------- AXI
  // Beats of the next burst: up to 16, and not past the end of the 4 KiB page.
  function automatic logic [7:0] mlkem_cop_burst_len(logic [63:0] addr, logic [23:0] beats_left);
    logic [9:0] to_4k;
    logic [23:0] n;
    to_4k = 10'((13'h1000 - {1'b0, addr[11:0]}) >> 3);
    n = beats_left;
    if (n > 24'd16) n = 24'd16;
    if (n > 24'(to_4k)) n = 24'(to_4k);
    return 8'(n);
  endfunction

endpackage
