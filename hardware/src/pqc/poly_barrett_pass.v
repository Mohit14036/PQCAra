`timescale 1ns/1ps
// poly_barrett_pass.v -- matches ref/poly.c's poly_reduce() EXACTLY:
//   for(i=0;i<256;i++) r[i] = barrett_reduce(r[i]);
// One coefficient per cycle, reusing the single already-verified
// barrett core. (Distinct from the internal barrett pass folded into
// polyvec_basemul_acc.v -- this is a standalone, reusable module for
// any later poly_reduce() call site, e.g. after polyvec_add.)

module poly_barrett_pass (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start_i,
    input  wire [4095:0] coeffs_in,
    output reg  [4095:0] coeffs_out,
    output reg            done
);

  reg signed [15:0] mem [0:255];
  reg [8:0] i_r;
  reg [3:0] drain_r;

  // Pipelined: coefficient i_r is read (1 cycle), reduced by a pipelined cell
  // (3 cycles) and written back to the same slot 4 cycles after it was
  // issued. Every coefficient is touched once, so there is no hazard.
  localparam integer LAT = 4;
  reg signed [15:0] cur;
  wire signed [15:0] result;
  always @(posedge clk) cur <= mem[i_r];
  barrett_pipe i_barrett (.clk(clk), .a(cur), .r(result));

  reg [LAT-1:0] pv;
  reg [8:0]     pidx [0:LAT-1];
  integer pi;

  integer li;
  typedef enum logic [1:0] {IDLE, RUN, FLUSH, DONE} state_e;
  state_e state_q, state_d;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) pv <= {LAT{1'b0}};
    else        pv <= {pv[LAT-2:0], (state_q == RUN)};
  end
  always @(posedge clk) begin
    pidx[0] <= i_r;
    for (pi = 1; pi < LAT; pi = pi + 1) pidx[pi] <= pidx[pi-1];
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q <= IDLE;
      done    <= 1'b0;
      drain_r <= 4'd0;
    end else begin
      state_q <= state_d;
      if (pv[LAT-1]) mem[pidx[LAT-1]] <= result;
      case (state_q)
        IDLE: begin
          done <= 1'b0;
          if (start_i) begin
            for (li = 0; li < 256; li = li + 1) mem[li] <= coeffs_in[16*li +: 16];
            i_r <= 9'd0;
          end
        end
        RUN: begin
          if (i_r == 9'd255) drain_r <= LAT;
          else               i_r <= i_r + 1;
        end
        FLUSH: if (drain_r != 4'd0) drain_r <= drain_r - 4'd1;
        DONE: begin
          for (li = 0; li < 256; li = li + 1) coeffs_out[16*li +: 16] <= mem[li];
          done <= 1'b1;
        end
        default: ;
      endcase
    end
  end

  always @(*) begin
    state_d = state_q;
    case (state_q)
      IDLE:  if (start_i) state_d = RUN;
      RUN:   if (i_r == 9'd255) state_d = FLUSH;
      FLUSH: if (drain_r == 4'd0) state_d = DONE;
      DONE:  state_d = IDLE;
      default: state_d = IDLE;
    endcase
  end

endmodule
