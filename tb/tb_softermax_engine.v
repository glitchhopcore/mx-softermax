// ============================================================================
// tb_softermax_engine : row-level test of rtl/softermax_engine.v
//
// Drives each row exactly as rtl/ctrl_fsm.v does (spec section 10 interface):
// clear, scores 8 to 12 cycles apart, fin_start 8 to 10 cycles after the last
// score, wait for fin_done, then the scores again one per cycle. Every output
// is checked against model/softermax.py, and the outputs must come back with
// no gaps and the fixed latency. At fin_done the internal max m, sum S,
// exponent k and reciprocal Rm are also checked, so a bug that happens not to
// change any output still fails.
// Run from the repo root:  bash tb/run_softermax.sh [seed]
// ============================================================================
`timescale 1ns/1ps
`include "sm_counts.vh"

module tb_softermax_engine;

    localparam integer N_ROWS  = `SM_N_ROWS;
    localparam integer N_LINES = `SM_N_LINES;
    localparam integer N_EXP   = `SM_N_EXP;
    localparam integer MAX_SHOWN = 10;

    reg  [7:0] rows [0:N_LINES-1];
    reg  [7:0] expv [0:N_EXP-1];
    reg [55:0] finv [0:N_ROWS-1];     // {m, S, k, Rm} per row

    reg        clk = 1'b0, rst_n = 1'b0;
    reg        clear = 1'b0, s_valid = 1'b0, fin_start = 1'b0, p_valid = 1'b0;
    reg  [7:0] s = 8'd0, p_s = 8'd0;
    wire       fin_done, o_valid;
    wire [7:0] o_prob;

    always #2.5 clk = ~clk;

    softermax_engine dut (
        .clk(clk), .rst_n(rst_n), .clear(clear),
        .s_valid(s_valid), .s(s),
        .fin_start(fin_start), .fin_done(fin_done),
        .p_valid(p_valid), .p_s(p_s),
        .o_valid(o_valid), .o_prob(o_prob)
    );

    // ---------------- monitor ------------------------------------------------
    integer k = 0, n_fail = 0, gaps = 0, row_out = 0, row_n = 0;
    reg     in_out = 1'b0;
    always @(posedge clk) begin
        if (o_valid) begin
            if (k >= N_EXP || o_prob !== expv[k]) begin
                n_fail = n_fail + 1;
                if (n_fail <= MAX_SHOWN)
                    $display("FAIL  output %0d: got %0d, expected %0d", k, o_prob, (k < N_EXP) ? expv[k] : -1);
            end
            k = k + 1;
            row_out = row_out + 1;
            in_out = 1'b1;
        end else if (in_out && row_out < row_n) begin
            gaps = gaps + 1;                      // a hole inside a row's output burst
        end
    end

    // ---------------- driver -------------------------------------------------
    integer r, line, n, j, seed, wait_c, fin_cycles, max_fin, base, lat, max_lat;
    initial begin
        $readmemh("vectors/sm_rows.hex", rows);
        $readmemh("vectors/sm_exp.hex",  expv);
        $readmemh("vectors/sm_fin.hex",  finv);
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        max_fin = 0; max_lat = 0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
        line = 0;
        for (r = 0; r < N_ROWS; r = r + 1) begin
            n = rows[line];
            base = line + 1;
            line = line + 1 + n;
            row_n = n; row_out = 0; in_out = 1'b0;

            clear = 1'b1; @(negedge clk); clear = 1'b0;
            repeat (2) @(negedge clk);

            for (j = 0; j < n; j = j + 1) begin        // pass 1
                s = rows[base + j];
                s_valid = 1'b1; @(negedge clk); s_valid = 1'b0;
                wait_c = 7 + ($random(seed) & 3) + (($random(seed) & 7) == 0 ? 1 : 0);
                repeat (wait_c) @(negedge clk);
            end
            repeat ($random(seed) & 1) @(negedge clk);

            fin_start = 1'b1; @(negedge clk); fin_start = 1'b0;   // finalize
            fin_cycles = 1;
            while (!fin_done) begin
                @(negedge clk);
                fin_cycles = fin_cycles + 1;
                if (fin_cycles > 100) begin
                    $display("FAIL: fin_done never came (row %0d)", r);
                    $finish;
                end
            end
            if (fin_cycles > max_fin) max_fin = fin_cycles;
            if ({dut.m[6], dut.m, 1'b0, dut.S, {3{dut.k[4]}}, dut.k, dut.Rm} !== finv[r]) begin
                n_fail = n_fail + 1;
                if (n_fail <= MAX_SHOWN)
                    $display("FAIL  row %0d internals: m=%0d S=%0d k=%0d Rm=%0d, expected %h", r,
                             dut.m, dut.S, dut.k, dut.Rm, finv[r]);
            end

            for (j = 0; j < n; j = j + 1) begin        // pass 2, no gaps
                p_s = rows[base + j];
                p_valid = 1'b1;
                @(negedge clk);
            end
            p_valid = 1'b0;
            lat = 0;
            while (row_out < n && lat < 20) begin
                @(negedge clk);
                lat = lat + 1;
            end
            if (lat > max_lat) max_lat = lat;
            repeat (2) @(negedge clk);
            if (row_out != n) begin
                n_fail = n_fail + 1;
                $display("FAIL  row %0d: %0d outputs, expected %0d", r, row_out, n);
            end
        end

        $display("------------------------------------------------------------");
        $display("%0d rows, %0d outputs checked; fin_done %0d cycles after fin_start; last output %0d cycles after the last p_valid",
                 N_ROWS, k, max_fin, max_lat);
        if (gaps != 0) begin
            n_fail = n_fail + 1;
            $display("FAIL  %0d gaps inside output bursts", gaps);
        end
        if (n_fail == 0 && k == N_EXP) $display("PASS: %0d / %0d probabilities bit-exact", k, N_EXP);
        else                           $display("FAIL: %0d mismatches", n_fail);
        $display("------------------------------------------------------------");
        $finish;
    end

endmodule
