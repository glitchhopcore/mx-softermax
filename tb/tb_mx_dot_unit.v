// ============================================================================
// tb_mx_dot_unit : self-checking testbench for rtl/mx_dot_unit.v
//
// Reads vectors made by model/gen_mx_dot_vectors.py, drives every beat with
// random bubbles on beat_valid, and checks every score against the Python
// model bit for bit ({nan, sat, score}).
//
// Run from the repo root:  bash tb/run_mx_dot.sh
// ============================================================================
`timescale 1ns/1ps
`include "mx_dot_counts.vh"

module tb_mx_dot_unit;

    localparam integer N_BEATS = `MX_N_BEATS;
    localparam integer N_KEYS  = `MX_N_KEYS;
    localparam integer MAX_SHOWN = 10;

    reg  [75:0] stim [0:N_BEATS-1];   // {pad, is_query[72], scale[71:64], data[63:0]}
    reg  [9:0]  expv [0:N_KEYS-1];    // {nan, sat, score}

    reg               clk = 1'b0;
    reg               rst_n = 1'b0;
    reg               clr = 1'b0;
    reg               beat_valid = 1'b0;
    reg               is_query = 1'b0;
    reg  [63:0]       beat_data = 64'd0;
    reg  [7:0]        scale_in = 8'd0;
    wire              score_valid;
    wire signed [7:0] score;
    wire              score_nan, score_sat;

    always #2.5 clk = ~clk;           // 200 MHz

    mx_dot_unit dut (
        .clk(clk), .rst_n(rst_n), .clr(clr),
        .beat_valid(beat_valid), .is_query(is_query),
        .beat_data(beat_data), .scale_in(scale_in),
        .score_valid(score_valid), .score(score),
        .score_nan(score_nan), .score_sat(score_sat)
    );

    // ---------------- driver: one beat per accepted cycle, random bubbles ---
    integer b, seed, n_bubbles;
    initial begin
        $readmemh("vectors/mx_dot_stim.hex", stim);
        $readmemh("vectors/mx_dot_exp.hex",  expv);
        seed = 7;
        n_bubbles = 0;
        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
        for (b = 0; b < N_BEATS; b = b + 1) begin
            while (($random(seed) & 3) == 0) begin   // ~25% bubbles
                beat_valid = 1'b0;
                beat_data  = {$random(seed), $random(seed)};   // junk while idle
                scale_in   = $random(seed);
                n_bubbles  = n_bubbles + 1;
                @(negedge clk);
            end
            beat_valid = 1'b1;
            is_query   = stim[b][72];
            scale_in   = stim[b][71:64];
            beat_data  = stim[b][63:0];
            @(negedge clk);
        end
        beat_valid = 1'b0;
        repeat (20) @(negedge clk);
        finish_check();
    end

    // ---------------- monitor: compare every score -------------------------
    integer k = 0, n_fail = 0;
    always @(posedge clk) begin
        if (score_valid) begin
            if (k >= N_KEYS) begin
                n_fail = n_fail + 1;
                $display("FAIL  extra score %0d beyond the %0d expected", k, N_KEYS);
            end else if ({score_nan, score_sat, score} !== expv[k]) begin
                n_fail = n_fail + 1;
                if (n_fail <= MAX_SHOWN)
                    $display("FAIL  key %0d: got nan=%b sat=%b score=%0d, expected nan=%b sat=%b score=%0d",
                             k, score_nan, score_sat, score,
                             expv[k][9], expv[k][8], $signed(expv[k][7:0]));
            end
            k = k + 1;
        end
    end

    task finish_check;
        begin
            if (k != N_KEYS) begin
                n_fail = n_fail + 1;
                $display("FAIL  got %0d scores, expected %0d", k, N_KEYS);
            end
            $display("------------------------------------------------------------");
            $display("%0d beats driven (%0d bubble cycles), %0d scores checked",
                     N_BEATS, n_bubbles, k);
            if (n_fail == 0) $display("PASS: %0d / %0d scores bit-exact", N_KEYS, N_KEYS);
            else             $display("FAIL: %0d mismatches", n_fail);
            $display("------------------------------------------------------------");
            $finish;
        end
    endtask

endmodule
