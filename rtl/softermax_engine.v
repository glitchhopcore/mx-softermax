`timescale 1ns/1ps
// ============================================================================
// softermax_engine : base-2 softmax with online normalization (spec section 10)
//
// Ports and timing follow the engine interface in spec section 10, which
// rtl/ctrl_fsm.v drives:
//   clear        1-cycle pulse at the start of each row
//   s_valid, s   pass 1: one Q6.2 score, at least 8 cycles apart
//   fin_start    1-cycle pulse, at least 8 cycles after the last s_valid
//   fin_done     1-cycle pulse when k and Rm are ready (18 cycles later)
//   p_valid, p_s pass 2: stored scores in key order, one per cycle, no gaps
//   o_valid, o_prob  one UQ1.7 result per p_valid, 3 cycles later, no gaps
//
// Pass 1 (2 cycles per score; scores are at least 8 cycles apart)
//   A: c = ceil(s/4); m' = max(m, c); shift = m' - m; d = s - 4m'
//   B: S = (S >> shift) + exp2q(d)                 (first score: S = exp2q(d))
// Finalize
//   leading-one detect on S -> k, M = S / 2^k (1.0 <= M < 2.0)
//   recip_div: Rm = floor(2^30 / M), 16 cycles
// Pass 2 (3-stage pipeline, one score per cycle)
//   1: e = exp2q(p_s - 4m)
//   2: P = e * Rm                                  (UQ2.30, at most 2^30)
//   3: p = RNE(P >> (23 + k)), saturated to 128    (UQ1.7)
//
// The exp2q unit is shared: pass 1 and pass 2 never overlap.
// NaN is handled outside: the top level forces outputs to 0 (D7).
// Bit-exact with model/softermax.py.
// ============================================================================
module softermax_engine (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       clear,
    input  wire       s_valid,
    input  wire [7:0] s,          // Q6.2 score (two's complement)
    input  wire       fin_start,
    output wire       fin_done,
    input  wire       p_valid,
    input  wire [7:0] p_s,        // Q6.2 score read back from the buffer
    output reg        o_valid,
    output reg  [7:0] o_prob      // UQ1.7, 128 = 1.0
);

    // ---------------------------------------------------------------------
    // Row state
    // ---------------------------------------------------------------------
    reg               first;      // no score seen yet in this row
    reg signed [6:0]  m;          // running max, whole numbers (D2)
    reg        [22:0] S;          // running sum, UQ8.15 (D3)

    wire signed [9:0] m10 = {{3{m[6]}}, m};

    // ---------------------------------------------------------------------
    // Shared exp2 unit
    // ---------------------------------------------------------------------
    reg               a_valid;    // pass-1 stage B is busy this cycle
    reg signed [9:0]  a_d;
    wire signed [9:0] p_s10 = {{2{p_s[7]}}, p_s};
    wire signed [9:0] d2    = p_s10 - (m10 <<< 2);      // pass 2 argument
    wire signed [9:0] d_sel = a_valid ? a_d : d2;
    wire       [15:0] e;

    exp2q u_exp2q (.d(d_sel), .e(e));

    // ---------------------------------------------------------------------
    // Pass 1, stage A: new max, shift, exponent argument
    // ---------------------------------------------------------------------
    wire signed [9:0] s10   = {{2{s[7]}}, s};
    wire signed [9:0] c10   = (s10 + 10'sd3) >>> 2;     // ceil(s / 4): -32 to 32
    wire              grow  = first || (c10 > m10);
    wire signed [9:0] m1    = grow ? c10 : m10;
    /* verilator lint_off UNUSEDSIGNAL */
    wire signed [9:0] dm    = m1 - m10;                  // 0 to 64 when not first
    /* verilator lint_on UNUSEDSIGNAL */
    wire        [6:0] shamt = first ? 7'd0 : dm[6:0];
    wire signed [9:0] d1    = s10 - (m1 <<< 2);          // -256 to 0

    reg               a_first;
    reg        [6:0]  a_shift;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            first   <= 1'b1;
            m       <= 7'sd0;
            a_valid <= 1'b0;
        end else if (clear) begin
            first   <= 1'b1;
            a_valid <= 1'b0;
        end else begin
            a_valid <= s_valid;
            if (s_valid) begin
                first <= 1'b0;
                m     <= m1[6:0];
            end
        end
    end

    always @(posedge clk) begin
        if (s_valid) begin
            a_first <= first;
            a_shift <= shamt;
            a_d     <= d1;
        end
    end

    // ---------------------------------------------------------------------
    // Pass 1, stage B: rescale the running sum and add the new term
    // ---------------------------------------------------------------------
    wire [22:0] S_base = a_first ? 23'd0 : (S >> a_shift);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)       S <= 23'd0;
        else if (clear)   S <= 23'd0;
        else if (a_valid) S <= S_base + {7'd0, e};
    end

    // ---------------------------------------------------------------------
    // Finalize: leading-one detect, normalize, divide
    // S is at least 19,484 (the max key alone contributes 2^-0.75 or more),
    // so its leading one is at bit 14 to 22.
    // ---------------------------------------------------------------------
    reg [4:0] p;
    integer   i;
    always @* begin
        p = 5'd14;
        for (i = 15; i <= 22; i = i + 1)
            if (S[i]) p = i[4:0];
    end

    /* verilator lint_off UNUSEDSIGNAL */
    wire [22:0] S_norm = (p == 5'd14) ? {S[21:0], 1'b0} : (S >> (p - 5'd15));
    /* verilator lint_on UNUSEDSIGNAL */
    wire [15:0] M      = S_norm[15:0];                   // 1.0 <= M < 2.0

    reg signed [4:0]  k;                                 // S = M * 2^k, k = -1 to 7
    /* verilator lint_off UNUSEDSIGNAL */
    wire signed [5:0] k6 = $signed({1'b0, p}) - 6'sd15;  // -1 to 7: fits in 5 bits
    /* verilator lint_on UNUSEDSIGNAL */
    always @(posedge clk) begin
        if (fin_start) k <= k6[4:0];
    end

    wire [15:0] Rm;

    recip_div u_recip (
        .clk(clk), .rst_n(rst_n), .clear(clear),
        .start(fin_start & ~clear), .M(M),
        .done(fin_done), .Rm(Rm)
    );

    // ---------------------------------------------------------------------
    // Pass 2: exp2, multiply, round and saturate
    // ---------------------------------------------------------------------
    reg        v1, v2;
    reg [15:0] e1;
    reg [30:0] P2;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v1      <= 1'b0;
            v2      <= 1'b0;
            o_valid <= 1'b0;
        end else begin
            v1      <= p_valid & ~clear;
            v2      <= v1;
            o_valid <= v2;
        end
    end

    /* verilator lint_off UNUSEDSIGNAL */
    wire [31:0] prod = e1 * Rm;                          // at most 2^30: bit 31 is always 0
    /* verilator lint_on UNUSEDSIGNAL */

    // round to nearest even after shifting right by 23 + k (22 to 30)
    wire [4:0]  sh   = k[4] ? 5'd22 : (5'd23 + {1'b0, k[3:0]});
    wire [30:0] y    = P2 >> sh;
    wire        g    = P2[sh - 5'd1];
    wire [30:0] lowm = (31'd1 << (sh - 5'd1)) - 31'd1;
    wire        r    = |(P2 & lowm);
    wire [30:0] z    = y + {30'd0, g & (r | y[0])};
    wire [7:0]  pr   = (z > 31'd128) ? 8'd128 : z[7:0];

    always @(posedge clk) begin
        if (p_valid) e1     <= e;
        if (v1)      P2     <= prod[30:0];
        if (v2)      o_prob <= pr;
    end

endmodule
