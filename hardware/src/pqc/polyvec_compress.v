`include "pqc_config.vh"
`timescale 1ns/1ps
// polyvec_compress.v -- matches ref/polyvec.c's polyvec_compress()
// EXACTLY for KYBER_POLYVECCOMPRESSEDBYTES == K*320 (K=3, the
// Kyber-768 default; 10-bit-per-coefficient compression):
//
//   for(i=0;i<KYBER_K;i++)
//     for(j=0;j<64;j++) {
//       for(k=0;k<4;k++) {
//         t[k] = a->vec[i].coeffs[4*j+k];
//         t[k] += ((int16_t)t[k]>>15) & KYBER_Q;    // positive rep
//         d0 = t[k]; d0<<=10; d0+=1665; d0*=1290167; d0>>=32;
//         t[k] = d0 & 0x3ff;
//       }
//       r[0]=t0[7:0];
//       r[1]=(t0>>8)|(t1<<2);
//       r[2]=(t1>>6)|(t2<<4);
//       r[3]=(t2>>4)|(t3<<6);
//       r[4]=(t3>>2);
//       r += 5;
//     }
//
// One group of 4 coefficients (-> 5 output bytes) per cycle, 64 groups
// per polynomial x 3 polynomials = 192 cycles total.

module polyvec_compress_serial (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start_i,
    input  wire [4095:0] a0_in, a1_in, a2_in,  // K=3 polys, 256 x signed 16-bit each
    output reg  [7679:0] bytes_out,             // 960 bytes = 3*320
    output reg            done
);

  localparam signed [15:0] KYBER_Q = 16'sd3329;

  reg signed [15:0] mem [0:255];
  reg [1:0] poly_idx;  // 0,1,2
  reg [5:0] grp_r;     // 0..63

  function automatic [9:0] compress10;
    input signed [15:0] u_in;
    reg signed [15:0] u_pos;
    reg [63:0] d0;
    begin
      u_pos = (u_in[15]) ? (u_in + KYBER_Q) : u_in;
      d0 = {48'b0, u_pos};
      d0 = d0 << 10;
      d0 = d0 + 64'd1665;
      d0 = d0 * 64'd1290167;
      d0 = d0 >> 32;
      compress10 = d0[9:0];
    end
  endfunction

  wire [9:0] t0 = compress10(mem[4*grp_r+0]);
  wire [9:0] t1 = compress10(mem[4*grp_r+1]);
  wire [9:0] t2 = compress10(mem[4*grp_r+2]);
  wire [9:0] t3 = compress10(mem[4*grp_r+3]);

  wire [7:0] rb0 = t0[7:0];
  wire [7:0] rb1 = {t1[5:0], t0[9:8]};
  wire [7:0] rb2 = {t2[3:0], t1[9:6]};
  wire [7:0] rb3 = {t3[1:0], t2[9:4]};
  wire [7:0] rb4 = t3[9:2];

  reg [7:0] out_mem [0:959];
  integer li;

  typedef enum logic [1:0] {IDLE, LOAD_POLY, RUN, DONE} state_e;
  state_e state_q, state_d;

  wire [9:0] out_base = ({4'b0, poly_idx} * 10'd320) + ({4'b0, grp_r} * 10'd5);

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q <= IDLE;
      done    <= 1'b0;
      poly_idx <= 2'd0;
    end else begin
      state_q <= state_d;
      case (state_q)
        IDLE: begin
          done <= 1'b0;
          if (start_i) begin
            poly_idx <= 2'd0;
            grp_r    <= 6'd0;
          end
        end
        LOAD_POLY: begin
          case (poly_idx)
            2'd0: for (li = 0; li < 256; li = li + 1) mem[li] = a0_in[16*li +: 16];
            2'd1: for (li = 0; li < 256; li = li + 1) mem[li] = a1_in[16*li +: 16];
            2'd2: for (li = 0; li < 256; li = li + 1) mem[li] = a2_in[16*li +: 16];
          endcase
          grp_r <= 6'd0;
        end
        RUN: begin
          out_mem[out_base+0] <= rb0;
          out_mem[out_base+1] <= rb1;
          out_mem[out_base+2] <= rb2;
          out_mem[out_base+3] <= rb3;
          out_mem[out_base+4] <= rb4;
          if (grp_r == 6'd63) begin
            poly_idx <= poly_idx + 1;
          end else begin
            grp_r <= grp_r + 1;
          end
        end
        DONE: begin
          for (li = 0; li < 960; li = li + 1) bytes_out[8*li +: 8] <= out_mem[li];
          done <= 1'b1;
        end
        default: ;
      endcase
    end
  end

  always @(*) begin
    state_d = state_q;
    case (state_q)
      IDLE: if (start_i) state_d = LOAD_POLY;
      LOAD_POLY: state_d = RUN;
      RUN: begin
        if (grp_r == 6'd63) begin
          if (poly_idx == 2'd2) state_d = DONE;
          else                  state_d = LOAD_POLY;
        end
      end
      DONE: state_d = IDLE;
      default: state_d = IDLE;
    endcase
  end

endmodule

// ---------------------------------------------------------------------------
// Build option PQC_COMPRESS (pqc_config.vh) selects the implementation:
//   0 : polyvec_compress_serial -- the original datapath, one 4-coefficient group per cycle (192 cycles).
//   1 : polyvec_compress_par    -- every group evaluated in the same cycle by the
//       same per-group function, result registered once (1 cycle).
// Both produce identical outputs. _par replicates the per-coefficient
// constant multiply for every coefficient, which synthesis maps onto
// hundreds to thousands of hardware multipliers; see PQC_OPTIMIZATION.md.
// ---------------------------------------------------------------------------

module polyvec_compress (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start_i,
    input  wire [4095:0] a0_in, a1_in, a2_in,
    output wire [7679:0] bytes_out,
    output wire          done
);
  generate
    if (`PQC_COMPRESS == 0) begin : g_serial
      polyvec_compress_serial u_blk (.clk(clk), .rst_n(rst_n), .start_i(start_i), .a0_in(a0_in), .a1_in(a1_in), .a2_in(a2_in), .bytes_out(bytes_out), .done(done));
    end else begin : g_par
      polyvec_compress_par u_blk (.clk(clk), .rst_n(rst_n), .start_i(start_i), .a0_in(a0_in), .a1_in(a1_in), .a2_in(a2_in), .bytes_out(bytes_out), .done(done));
    end
  endgenerate
endmodule

module polyvec_compress_par (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start_i,
    input  wire [4095:0] a0_in, a1_in, a2_in,
    output reg  [7679:0] bytes_out,
    output reg            done
);
  localparam signed [15:0] KYBER_Q = 16'sd3329;
  function automatic [9:0] compress10;
    input signed [15:0] u_in;
    reg signed [15:0] u_pos;
    reg [63:0] d0;
    begin
      u_pos = (u_in[15]) ? (u_in + KYBER_Q) : u_in;
      d0 = {48'b0, u_pos};
      d0 = d0 << 10;
      d0 = d0 + 64'd1665;
      d0 = d0 * 64'd1290167;
      d0 = d0 >> 32;
      compress10 = d0[9:0];
    end
  endfunction
  wire [4095:0] av [0:2];
  assign av[0] = a0_in; assign av[1] = a1_in; assign av[2] = a2_in;
  wire [7679:0] comb;
  genvar gp, gg;
  generate
    for (gp = 0; gp < 3; gp = gp + 1) begin : g_p
      for (gg = 0; gg < 64; gg = gg + 1) begin : g_g
        wire [9:0] t0 = compress10(av[gp][16*(4*gg+0) +: 16]);
        wire [9:0] t1 = compress10(av[gp][16*(4*gg+1) +: 16]);
        wire [9:0] t2 = compress10(av[gp][16*(4*gg+2) +: 16]);
        wire [9:0] t3 = compress10(av[gp][16*(4*gg+3) +: 16]);
        assign comb[8*(320*gp + 5*gg) +: 40] = {t3, t2, t1, t0};
      end
    end
  endgenerate
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      done <= 1'b0;
    end else begin
      done <= start_i;
      if (start_i) begin
        bytes_out <= comb;
      end
    end
  end
endmodule
