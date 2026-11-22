`include "pqc_config.vh"
// =============================================================
// keccak_f1600.v -- Keccak-f[1600] permutation core
//
// R rounds per clock cycle (parameter R, a divisor of 24): R copies of
// the round function theta -> rho+pi -> chi -> iota are chained
// combinationally between state-register updates, so the permutation
// takes 24/R cycles. R=1 is the classic iterative core with a single
// round datapath; larger R trades area and critical-path length for
// latency.
//
// State layout: state[x][y] is a 64-bit lane, x,y in 0..4
// (the standard Keccak x,y,z coordinate convention).
//
// Round constants and rotation offsets are the FIPS 202 tables; the
// block is checked against the SHA-3 / SHAKE known-answer tests.
// =============================================================

module keccak_f1600 #(
    parameter integer R = `PQC_KECCAK_R
) (
    input  wire            clk,
    input  wire            rst_n,
    input  wire            start,        // pulse: load state_in, begin 24 rounds
    input  wire [1599:0]   state_in,     // caller has already XORed in the rate bits
    output reg  [1599:0]   state_out,    // valid when done=1
    output reg              done
);

    // -----------------------------------------------------------
    // Round constants (24 rounds), FIPS 202 Appendix B
    // -----------------------------------------------------------
    reg [63:0] rc [0:23];
    initial begin
        rc[0]  = 64'h0000000000000001; rc[1]  = 64'h0000000000008082;
        rc[2]  = 64'h800000000000808A; rc[3]  = 64'h8000000080008000;
        rc[4]  = 64'h000000000000808B; rc[5]  = 64'h0000000080000001;
        rc[6]  = 64'h8000000080008081; rc[7]  = 64'h8000000000008009;
        rc[8]  = 64'h000000000000008A; rc[9]  = 64'h0000000000000088;
        rc[10] = 64'h0000000080008009; rc[11] = 64'h000000008000000A;
        rc[12] = 64'h000000008000808B; rc[13] = 64'h800000000000008B;
        rc[14] = 64'h8000000000008089; rc[15] = 64'h8000000000008003;
        rc[16] = 64'h8000000000008002; rc[17] = 64'h8000000000000080;
        rc[18] = 64'h000000000000800A; rc[19] = 64'h800000008000000A;
        rc[20] = 64'h8000000080008081; rc[21] = 64'h8000000000008080;
        rc[22] = 64'h0000000080000001; rc[23] = 64'h8000000080008008;
    end

    // -----------------------------------------------------------
    // Rho rotation offsets, indexed [x][y]
    // -----------------------------------------------------------
    function [7:0] rho_offset;
        input [2:0] x, y;
        begin
            case ({x, y})
                {3'd0,3'd0}: rho_offset = 0;   {3'd1,3'd0}: rho_offset = 1;
                {3'd2,3'd0}: rho_offset = 62;  {3'd3,3'd0}: rho_offset = 28;
                {3'd4,3'd0}: rho_offset = 27;
                {3'd0,3'd1}: rho_offset = 36;  {3'd1,3'd1}: rho_offset = 44;
                {3'd2,3'd1}: rho_offset = 6;   {3'd3,3'd1}: rho_offset = 55;
                {3'd4,3'd1}: rho_offset = 20;
                {3'd0,3'd2}: rho_offset = 3;   {3'd1,3'd2}: rho_offset = 10;
                {3'd2,3'd2}: rho_offset = 43;  {3'd3,3'd2}: rho_offset = 25;
                {3'd4,3'd2}: rho_offset = 39;
                {3'd0,3'd3}: rho_offset = 41;  {3'd1,3'd3}: rho_offset = 45;
                {3'd2,3'd3}: rho_offset = 15;  {3'd3,3'd3}: rho_offset = 21;
                {3'd4,3'd3}: rho_offset = 8;
                {3'd0,3'd4}: rho_offset = 18;  {3'd1,3'd4}: rho_offset = 2;
                {3'd2,3'd4}: rho_offset = 61;  {3'd3,3'd4}: rho_offset = 56;
                {3'd4,3'd4}: rho_offset = 14;
                default:     rho_offset = 0;
            endcase
        end
    endfunction

    function [63:0] rotl64;
        input [63:0] v;
        input [7:0]  n;
        begin
            rotl64 = (v << n) | (v >> (64 - n));
        end
    endfunction

        // -----------------------------------------------------------
    // One Keccak-f[1600] round on the flat state.
    // Lane (x,y) is state[(5*y + x)*64 +: 64].
    // -----------------------------------------------------------
    function automatic [1599:0] keccak_round;
        input [1599:0] s;
        input [63:0]   rcv;
        reg [63:0] c [0:4];
        reg [63:0] d [0:4];
        reg [1599:0] th, pi, ch;
        integer x, y;
        begin
            // theta
            for (x = 0; x < 5; x = x + 1)
                c[x] = s[(x)*64 +: 64] ^ s[(5+x)*64 +: 64] ^ s[(10+x)*64 +: 64] ^
                       s[(15+x)*64 +: 64] ^ s[(20+x)*64 +: 64];
            for (x = 0; x < 5; x = x + 1)
                d[x] = c[(x+4)%5] ^ rotl64(c[(x+1)%5], 1);
            for (x = 0; x < 5; x = x + 1)
                for (y = 0; y < 5; y = y + 1)
                    th[(5*y+x)*64 +: 64] = s[(5*y+x)*64 +: 64] ^ d[x];
            // rho + pi: lane'[y][2x+3y mod 5] = rho(lane[x][y])
            for (x = 0; x < 5; x = x + 1)
                for (y = 0; y < 5; y = y + 1)
                    pi[(5*((2*x+3*y)%5) + y)*64 +: 64] =
                        rotl64(th[(5*y+x)*64 +: 64], rho_offset(x[2:0], y[2:0]));
            // chi
            for (x = 0; x < 5; x = x + 1)
                for (y = 0; y < 5; y = y + 1)
                    ch[(5*y+x)*64 +: 64] = pi[(5*y+x)*64 +: 64] ^
                        ((~pi[(5*y+(x+1)%5)*64 +: 64]) & pi[(5*y+(x+2)%5)*64 +: 64]);
            // iota
            ch[63:0] = ch[63:0] ^ rcv;
            keccak_round = ch;
        end
    endfunction

    // -----------------------------------------------------------
    // State register and R chained rounds
    // -----------------------------------------------------------
    reg  [1599:0] st_q;
    reg  [4:0]    round;   // index of the first round evaluated this cycle
    wire [1599:0] chain [0:R];
    assign chain[0] = st_q;
    genvar gr;
    generate
        for (gr = 0; gr < R; gr = gr + 1) begin : g_round
            assign chain[gr+1] = keccak_round(chain[gr], rc[round + gr]);
        end
    endgenerate

    // -----------------------------------------------------------
    // Control FSM: load on start, advance R rounds per clock,
    // done pulses for one cycle after round 23 completes.
    // -----------------------------------------------------------
    localparam IDLE = 2'd0, RUN = 2'd1, DONE = 2'd2;
    reg [1:0] state_fsm;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_fsm <= IDLE;
            round     <= 5'd0;
            done      <= 1'b0;
        end else begin
            case (state_fsm)
                IDLE: begin
                    done <= 1'b0;
                    if (start) begin
                        st_q      <= state_in;
                        round     <= 5'd0;
                        state_fsm <= RUN;
                    end
                end

                RUN: begin
                    st_q <= chain[R];
                    if (round == 5'd24 - R) begin
                        state_fsm <= DONE;
                    end else begin
                        round <= round + R;
                    end
                end

                DONE: begin
                    state_out <= st_q;
                    done      <= 1'b1;
                    state_fsm <= IDLE;
                end

                default: state_fsm <= IDLE;
            endcase
        end
    end

endmodule
