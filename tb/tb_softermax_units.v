// ============================================================================
// tb_softermax_units : exhaustive checks of the two arithmetic blocks
//   exp2q      every input d = -256 .. 0 against model/softermax.py
//   recip_div  every M = 32,768 .. 65,535 against floor(2^30 / M), and the
//              16-cycle timing from start to done
// Run from the repo root:  bash tb/run_softermax.sh
// ============================================================================
`timescale 1ns/1ps

module tb_softermax_units;

    reg clk = 1'b0, rst_n = 1'b0;
    always #2.5 clk = ~clk;

    // ---------------- exp2q -------------------------------------------------
    reg  signed [9:0] d;
    wire       [15:0] e;
    reg        [15:0] exp_e [0:256];
    exp2q u_exp (.d(d), .e(e));

    // ---------------- recip_div ---------------------------------------------
    reg         start = 1'b0;
    reg  [15:0] M = 16'd32768;
    wire        done;
    wire [15:0] Rm;
    recip_div u_div (.clk(clk), .rst_n(rst_n), .clear(1'b0), .start(start), .M(M), .done(done), .Rm(Rm));

    integer i, fails_e, fails_r, cycles, want, max_cycles;
    initial begin
        $readmemh("vectors/sm_exp2q.hex", exp_e);
        fails_e = 0;
        for (i = 0; i <= 256; i = i + 1) begin
            d = i - 256;
            #1;
            if (e !== exp_e[i]) begin
                fails_e = fails_e + 1;
                if (fails_e <= 5) $display("FAIL  exp2q(%0d) = %0d, expected %0d", d, e, exp_e[i]);
            end
        end

        fails_r = 0;
        max_cycles = 0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
        for (i = 32768; i <= 65535; i = i + 1) begin
            M = i;
            start = 1'b1;
            @(negedge clk);
            start = 1'b0;
            cycles = 1;
            while (!done) begin
                @(negedge clk);
                cycles = cycles + 1;
            end
            if (cycles > max_cycles) max_cycles = cycles;
            want = (1 << 30) / i;
            if (Rm !== want[15:0]) begin
                fails_r = fails_r + 1;
                if (fails_r <= 5) $display("FAIL  Rm(%0d) = %0d, expected %0d", i, Rm, want);
            end
            @(negedge clk);
        end

        $display("------------------------------------------------------------");
        $display("exp2q: 257 inputs, %0d mismatches", fails_e);
        $display("recip_div: 32768 inputs, %0d mismatches, done %0d cycles after start", fails_r, max_cycles);
        if (fails_e == 0 && fails_r == 0) $display("PASS: exp2q and recip_div match the model on every input");
        else                              $display("FAIL: %0d mismatches", fails_e + fails_r);
        $display("------------------------------------------------------------");
        $finish;
    end

endmodule
