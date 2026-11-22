// ============================================================================
// tb_mxattn_top : self-checking testbench for the whole core (rtl/mxattn_top.v)
//
// Reads vectors made by model/gen_top_vectors.py, drives every beat with the
// valid/ready handshake and random gaps, and checks every output (probability,
// out_last and the three flags) against the chained Python models.
//
// Two modes:
//   default       compiled with tb/softermax_engine_stub.v; checks that every
//                 score reaches the right output slot (expects top_exp_stub.hex)
//   +define+FULL  compiled with the real rtl/softermax_engine.v; checks the
//                 probabilities bit for bit (expects top_exp_full.hex)
// Plusargs: +seed=N (gap pattern), +nobubbles (no gaps, for latency)
//
// Gate-level use (tb/run_gate.sh): the same bench runs on the synthesized or
// routed netlist, because it only touches the chip's pins. Inputs change 1 ns
// after a rising edge (inside the 1.5 ns input delay in syn/constraints.sdc)
// and everything is sampled 4 ns after it, 1 ns before the next edge, so the
// checks are the same with zero delays (RTL) and with real cell delays (SDF).
//   +define+SDF=\"file.sdf\"  back-annotate cell and wire delays
//   +define+VCD=\"file.vcd\"  dump every signal for one row only and stop the
//                            run when that row's outputs are done: the zip has
//                            to stay under 10 MB. +vcd_row=N picks the row
//                            (default 2, the 16-key row; 0 is the 128-key row)
//
// Run from the repo root:  bash tb/run_top.sh [seed]   (RTL)
//                          bash tb/run_gate.sh syn|pnr (netlists)
// ============================================================================
`timescale 1ns/1ps
`include "top_counts.vh"

module tb_mxattn_top;

    localparam integer N_BEATS   = `TOP_N_BEATS;
    localparam integer N_OUT     = `TOP_N_OUT;
    localparam integer MAX_SHOWN = 10;

    reg  [75:0] stim [0:N_BEATS-1];   // {pad, load_query[73], row_last[72], scale[71:64], data[63:0]}
    reg  [11:0] expv [0:N_OUT-1];     // {nan, sat, len, last, prob}

    reg         clk = 1'b0, rst_n = 1'b0;
    reg         in_valid = 1'b0, load_query = 1'b0, row_last = 1'b0;
    reg  [63:0] in_data = 64'd0;
    reg  [7:0]  scale_in = 8'd0;
    wire        in_ready, out_valid, out_last, flag_nan, flag_sat, flag_len;
    wire [7:0]  out_prob;

    always #2.5 clk = ~clk;           // 200 MHz

    localparam real DRV = 1.0;        // inputs change this long after a rising edge
    localparam real SMP = 4.0;        // all signals are sampled this long after it

    mxattn_top dut (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_ready(in_ready), .in_data(in_data), .scale_in(scale_in),
        .load_query(load_query), .row_last(row_last), .fmt_sel(1'b0),
        .out_valid(out_valid), .out_prob(out_prob), .out_last(out_last),
        .flag_nan(flag_nan), .flag_sat(flag_sat), .flag_len(flag_len)
    );

    // ---------------- driver: hold each beat until accepted, random gaps ----
    integer b, seed, n_bubbles, cycle;
    reg     bubbles;
    initial begin
`ifdef FULL
        $readmemh("vectors/top_exp_full.hex", expv);
`else
        $readmemh("vectors/top_exp_stub.hex", expv);
`endif
        $readmemh("vectors/top_stim.hex", stim);
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        bubbles = !$test$plusargs("nobubbles");
        n_bubbles = 0;
        repeat (4) begin @(posedge clk); #DRV; end
        rst_n = 1'b1;
        repeat (3) begin @(posedge clk); #DRV; end     // reset synchronizer releases
        for (b = 0; b < N_BEATS; b = b + 1) begin
            while (bubbles && (($random(seed) & 3) == 0)) begin   // ~25% gaps
                in_valid = 1'b0;
                in_data  = {$random(seed), $random(seed)};
                n_bubbles = n_bubbles + 1;
                @(posedge clk); #DRV;
            end
            in_valid   = 1'b1;
            load_query = stim[b][73];
            row_last   = stim[b][72];
            scale_in   = stim[b][71:64];
            in_data    = stim[b][63:0];
            #(SMP - DRV);                                  // sample point before the edge
            while (!in_ready) begin @(posedge clk); #SMP; end
            @(posedge clk); #DRV;                          // accepted on that edge
        end
        in_valid = 1'b0;
        row_last = 1'b0;
    end

    // ---------------- monitor: every output against the model --------------
    integer k = 0, n_fail = 0, row_start_cycle = -1, row0_latency = -1, rows_done = 0;
    always @(posedge clk) begin
        #SMP;                       // values that the next rising edge will see
        cycle = cycle + 1;
        if (in_valid && in_ready && load_query && row_start_cycle < 0) row_start_cycle = cycle;
        if (out_valid) begin
            if (k >= N_OUT) begin
                n_fail = n_fail + 1;
                $display("FAIL  extra output %0d beyond the %0d expected", k, N_OUT);
            end else if ({flag_nan, flag_sat, flag_len, out_last, out_prob} !== expv[k]) begin
                n_fail = n_fail + 1;
                if (n_fail <= MAX_SHOWN)
                    $display("FAIL  output %0d: got nan=%b sat=%b len=%b last=%b prob=%0d, expected nan=%b sat=%b len=%b last=%b prob=%0d",
                             k, flag_nan, flag_sat, flag_len, out_last, out_prob,
                             expv[k][11], expv[k][10], expv[k][9], expv[k][8], expv[k][7:0]);
            end
            if (out_last && row0_latency < 0) row0_latency = cycle - row_start_cycle + 1;
            if (out_last) rows_done = rows_done + 1;
            k = k + 1;
            if (k == N_OUT) begin
                repeat (40) @(posedge clk);
                finish_check();
            end
        end
    end
    initial cycle = 0;

`ifdef SDF
    initial $sdf_annotate(`SDF, dut);
`endif
`ifdef VCD
    // one row only: start right after the previous row's last output, stop a
    // few cycles after this row's last output
    integer vcd_row, vcd_start;
    initial begin
        if (!$value$plusargs("vcd_row=%d", vcd_row)) vcd_row = 2;
        $dumpfile(`VCD);
        wait (rows_done == vcd_row);
        vcd_start = cycle;
        $dumpvars(0, dut);
        wait (rows_done == vcd_row + 1);
        repeat (8) @(posedge clk);
        $dumpflush;
        $display("------------------------------------------------------------");
        $display("VCD: row %0d dumped to %s, cycles %0d to %0d", vcd_row, `VCD, vcd_start, cycle);
        if (n_fail == 0) $display("PASS: %0d outputs checked up to the end of that row", k);
        else             $display("FAIL: %0d mismatches in the first %0d outputs", n_fail, k);
        $display("------------------------------------------------------------");
        $finish;
    end
`endif

    initial begin
        #(5.0 * (N_BEATS * 4 + 20000));
        $display("FAIL  timeout: %0d of %0d outputs received", k, N_OUT);
        $display("FAIL: timeout");
        $finish;
    end

    task finish_check;
        begin
            if (k != N_OUT) begin
                n_fail = n_fail + 1;
                $display("FAIL  got %0d outputs, expected %0d", k, N_OUT);
            end
            $display("------------------------------------------------------------");
            $display("%0d beats driven (%0d gap cycles), %0d outputs checked", N_BEATS, n_bubbles, k);
            $display("first row (128 keys): %0d cycles from its first beat to out_last", row0_latency);
            if (n_fail == 0) $display("PASS: %0d / %0d outputs and flags match the model", N_OUT, N_OUT);
            else             $display("FAIL: %0d mismatches", n_fail);
            $display("------------------------------------------------------------");
            $finish;
        end
    endtask

endmodule
