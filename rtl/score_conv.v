`timescale 1ns/1ps
// ============================================================================
// score_conv : MX score converter (spec section 9)
//
// Folds the x1/8, both MXINT8 implicit scales and both block scales into one
// shift per block, adds the two blocks on a 32-bit grid with 16 guard bits,
// then rounds to nearest-even and saturates to a Q6.2 score.
//
//   sh_b = E_b - 251
//   sh_b >= 0 : T_b = P_b << sh_b          (saturate to 32-bit signed)
//   sh_b <  0 : T_b = P_b >>> -sh_b        (floor; sticky = OR of lost bits)
//   X = T_0 + T_1 ; RNE on bit 15 ; saturate to [-128, 127]
//
// Pipeline: 2 stages (A: align, B: add + round + saturate).
// Bit-exact with model/mx_dot.py (align, round_saturate).
// ============================================================================
module score_conv (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               clr,        // flush the pipeline
    input  wire               in_valid,
    input  wire signed [20:0] p0,         // block 0 partial
    input  wire signed [20:0] p1,         // block 1 partial
    input  wire        [8:0]  e0,         // block 0 exponent sum (Eq0 + Ek0)
    input  wire        [8:0]  e1,         // block 1 exponent sum (Eq1 + Ek1)
    input  wire               nan_in,     // any of the four scales was 0xFF
    output reg                out_valid,
    output reg  signed [7:0]  score,      // Q6.2
    output reg                out_nan,
    output reg                out_sat
);

    localparam signed [10:0] SHIFT_OFFSET = 11'sd251;

    // ---------------------------------------------------------------------
    // align: returns {sat, sticky, T[31:0]}
    // ---------------------------------------------------------------------
    function automatic [33:0] align;
        input signed [20:0] p;
        input        [8:0]  e;
        reg signed [10:0] sh;
        reg signed [10:0] nsh;      // -sh, the right-shift amount
        reg        [4:0]  n;        // right-shift amount, clamped to 21
        reg signed [51:0] wide;     // p << sh for sh <= 31
        reg signed [20:0] rs;
        reg        [21:0] mask;
        begin
            sh = $signed({2'b00, e}) - SHIFT_OFFSET;
            if (sh >= 0) begin
                if (p == 21'sd0) begin
                    align = {1'b0, 1'b0, 32'd0};
                end else if (sh > 31) begin
                    align = {1'b1, 1'b0, (p[20] ? 32'h8000_0000 : 32'h7FFF_FFFF)};
                end else begin
                    wide = {{31{p[20]}}, p} <<< sh[4:0];
                    // fits in 32-bit signed iff bits [51:31] are all equal
                    if (wide[51:31] == {21{1'b0}} || wide[51:31] == {21{1'b1}})
                        align = {1'b0, 1'b0, wide[31:0]};
                    else
                        align = {1'b1, 1'b0, (p[20] ? 32'h8000_0000 : 32'h7FFF_FFFF)};
                end
            end else begin
                nsh  = -sh;
                n    = (nsh > 11'sd21) ? 5'd21 : nsh[4:0];
                rs   = p >>> n;
                mask = (22'd1 << n) - 22'd1;
                align = {1'b0, |({p[20], p} & mask), {{11{rs[20]}}, rs}};
            end
        end
    endfunction

    // ---------------------------------------------------------------------
    // Stage A: align both blocks
    // ---------------------------------------------------------------------
    wire [33:0] a0 = align(p0, e0);
    wire [33:0] a1 = align(p1, e1);

    reg               sa_valid;
    reg signed [31:0] sa_t0, sa_t1;
    reg               sa_sticky, sa_sat, sa_nan;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)   sa_valid <= 1'b0;
        else if (clr) sa_valid <= 1'b0;
        else          sa_valid <= in_valid;
    end

    always @(posedge clk) begin
        if (in_valid) begin
            sa_t0     <= a0[31:0];
            sa_t1     <= a1[31:0];
            sa_sticky <= a0[32] | a1[32];
            sa_sat    <= a0[33] | a1[33];
            sa_nan    <= nan_in;
        end
    end

    // ---------------------------------------------------------------------
    // Stage B: add, round to nearest even, saturate
    // ---------------------------------------------------------------------
    wire signed [32:0] x   = {sa_t0[31], sa_t0} + {sa_t1[31], sa_t1};
    wire signed [16:0] y   = x[32:16];                          // floor(x / 2^16)
    wire               g   = x[15];
    wire               r   = (|x[14:0]) | sa_sticky;
    wire               inc = g & (r | y[0]);
    wire signed [17:0] z   = {y[16], y} + {17'd0, inc};
    wire               z_hi = (z > 18'sd127);
    wire               z_lo = (z < -18'sd128);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)   out_valid <= 1'b0;
        else if (clr) out_valid <= 1'b0;
        else          out_valid <= sa_valid;
    end

    always @(posedge clk) begin
        if (sa_valid) begin
            out_nan <= sa_nan;
            if (sa_nan) begin                   // NaN: score forced to 0 (D7)
                score   <= 8'sd0;
                out_sat <= 1'b0;
            end else begin
                score   <= z_hi ? 8'sd127 : z_lo ? -8'sd128 : z[7:0];
                out_sat <= sa_sat | z_hi | z_lo;
            end
        end
    end

endmodule
