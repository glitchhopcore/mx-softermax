`timescale 1ns/1ps
// ============================================================================
// mx_dot_unit : MXINT8 dot product + score converter (spec sections 8 and 9)
//
// One 64-element vector arrives as 8 beats of 8 elements. Beats 0-3 are MX
// block 0, beats 4-7 are block 1; scale_in is sampled on beats 0 and 4.
// The query vector (is_query = 1) is stored; each key vector then produces
// one Q6.2 score, 6 cycles after its last beat is accepted.
//
// Pipeline
//   S1  register the accepted beat
//   S2  8 signed int8 x int8 multiplies         (+ block exponent sums)
//   S3  3-level adder tree, 8 -> 1 (19 bits)
//   S4  4-beat block accumulator (21 bits) -> P0, P1
//   score_conv: 2 stages (align, add + RNE + saturate)
//
// Beat counter re-aligns to 0 at the start of every query, so a row always
// starts clean. clr flushes all in-flight work (for aborted rows).
// ============================================================================
module mx_dot_unit (
    input  wire              clk,
    input  wire              rst_n,       // from the top-level reset synchronizer
    input  wire              clr,         // synchronous flush (abort / new row)
    input  wire              beat_valid,  // in_valid & in_ready
    input  wire              is_query,    // load_query for this beat
    input  wire [63:0]       beat_data,   // element i in bits [8i+7:8i]
    input  wire [7:0]        scale_in,    // E8M0, used on beats 0 and 4
    output wire              score_valid,
    output wire signed [7:0] score,       // Q6.2
    output wire              score_nan,
    output wire              score_sat
);

    // ---------------------------------------------------------------------
    // Beat counter
    // ---------------------------------------------------------------------
    reg  [2:0] beat_cnt;
    reg        last_was_query;
    wire       q_start  = is_query & ~last_was_query;   // first beat of a query
    wire [2:0] beat_idx = q_start ? 3'd0 : beat_cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            beat_cnt       <= 3'd0;
            last_was_query <= 1'b0;
        end else if (clr) begin
            beat_cnt       <= 3'd0;
            last_was_query <= 1'b0;
        end else if (beat_valid) begin
            beat_cnt       <= beat_idx + 3'd1;
            last_was_query <= is_query;
        end
    end

    // ---------------------------------------------------------------------
    // S1: input register
    // ---------------------------------------------------------------------
    reg        s1_valid, s1_query;
    reg [2:0]  s1_idx;
    reg [63:0] s1_data;
    reg [7:0]  s1_scale;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)   s1_valid <= 1'b0;
        else if (clr) s1_valid <= 1'b0;
        else          s1_valid <= beat_valid;
    end

    always @(posedge clk) begin
        if (beat_valid) begin
            s1_query <= is_query;
            s1_idx   <= beat_idx;
            s1_data  <= beat_data;
            s1_scale <= scale_in;
        end
    end

    // ---------------------------------------------------------------------
    // Query register: 8 beats x 64 bits + 2 scales (written from S1)
    // ---------------------------------------------------------------------
    reg [63:0] qreg [0:7];
    reg [7:0]  qscale0, qscale1;

    always @(posedge clk) begin
        if (s1_valid && s1_query) begin
            qreg[s1_idx] <= s1_data;
            if (s1_idx == 3'd0) qscale0 <= s1_scale;
            if (s1_idx == 3'd4) qscale1 <= s1_scale;
        end
    end

    wire s1_key = s1_valid & ~s1_query;
    wire [63:0] q_beat = qreg[s1_idx];

    // ---------------------------------------------------------------------
    // S2: 8 lane multiplies, plus block exponent sums on beats 0 and 4
    // ---------------------------------------------------------------------
    reg               s2_valid;
    reg [2:0]         s2_idx;
    reg signed [15:0] s2_prod [0:7];
    reg [8:0]         e0_r, e1_r;          // Eq_b + Ek_b
    reg               nan0_r, nan1_r;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)   s2_valid <= 1'b0;
        else if (clr) s2_valid <= 1'b0;
        else          s2_valid <= s1_key;
    end

    integer i;
    always @(posedge clk) begin
        if (s1_key) begin
            s2_idx <= s1_idx;
            for (i = 0; i < 8; i = i + 1)
                s2_prod[i] <= $signed(q_beat[8*i +: 8]) * $signed(s1_data[8*i +: 8]);
            if (s1_idx == 3'd0) begin
                e0_r   <= {1'b0, qscale0} + {1'b0, s1_scale};
                nan0_r <= (qscale0 == 8'hFF) | (s1_scale == 8'hFF);
            end
            if (s1_idx == 3'd4) begin
                e1_r   <= {1'b0, qscale1} + {1'b0, s1_scale};
                nan1_r <= (qscale1 == 8'hFF) | (s1_scale == 8'hFF);
            end
        end
    end

    // ---------------------------------------------------------------------
    // S3: adder tree, 8 x 16 bit -> 19 bit (exact)
    // ---------------------------------------------------------------------
    wire signed [16:0] l1_0 = s2_prod[0] + s2_prod[1];
    wire signed [16:0] l1_1 = s2_prod[2] + s2_prod[3];
    wire signed [16:0] l1_2 = s2_prod[4] + s2_prod[5];
    wire signed [16:0] l1_3 = s2_prod[6] + s2_prod[7];
    wire signed [17:0] l2_0 = l1_0 + l1_1;
    wire signed [17:0] l2_1 = l1_2 + l1_3;
    wire signed [18:0] l3   = l2_0 + l2_1;

    reg               s3_valid;
    reg [2:0]         s3_idx;
    reg signed [18:0] s3_sum;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)   s3_valid <= 1'b0;
        else if (clr) s3_valid <= 1'b0;
        else          s3_valid <= s2_valid;
    end

    always @(posedge clk) begin
        if (s2_valid) begin
            s3_idx <= s2_idx;
            s3_sum <= l3;
        end
    end

    // ---------------------------------------------------------------------
    // S4: block accumulator; hand both blocks to the score converter
    // ---------------------------------------------------------------------
    reg  signed [20:0] acc;
    wire signed [20:0] s3_sum21 = {{2{s3_sum[18]}}, s3_sum};   // sign-extend to 21 bits
    wire signed [20:0] acc_next = (s3_idx[1:0] == 2'd0) ? s3_sum21 : acc + s3_sum21;
    wire               blk_done = s3_valid & (s3_idx[1:0] == 2'd3);

    reg signed [20:0] p0_hold;             // block 0 waits here for block 1
    reg [8:0]         e0_hold;
    reg               nan0_hold;

    reg               cv_valid;
    reg signed [20:0] cv_p0, cv_p1;
    reg [8:0]         cv_e0, cv_e1;
    reg               cv_nan;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)   cv_valid <= 1'b0;
        else if (clr) cv_valid <= 1'b0;
        else          cv_valid <= blk_done & s3_idx[2];
    end

    always @(posedge clk) begin
        if (s3_valid) acc <= acc_next;
        if (blk_done && !s3_idx[2]) begin  // block 0 done (beat 3)
            p0_hold   <= acc_next;
            e0_hold   <= e0_r;
            nan0_hold <= nan0_r;
        end
        if (blk_done && s3_idx[2]) begin   // block 1 done (beat 7)
            cv_p0  <= p0_hold;
            cv_e0  <= e0_hold;
            cv_p1  <= acc_next;
            cv_e1  <= e1_r;
            cv_nan <= nan0_hold | nan1_r;
        end
    end

    // ---------------------------------------------------------------------
    // Score converter (2 more stages)
    // ---------------------------------------------------------------------
    score_conv u_score_conv (
        .clk       (clk),
        .rst_n     (rst_n),
        .clr       (clr),
        .in_valid  (cv_valid),
        .p0        (cv_p0),
        .p1        (cv_p1),
        .e0        (cv_e0),
        .e1        (cv_e1),
        .nan_in    (cv_nan),
        .out_valid (score_valid),
        .score     (score),
        .out_nan   (score_nan),
        .out_sat   (score_sat)
    );

endmodule
