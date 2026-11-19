
`timescale 1ns/1ps

module tb_softermax;

    //========================================
    // Signals
    //========================================

    reg clk;
    reg rst;

    reg in_valid;
    wire in_ready;
    reg signed [7:0] in_score;

    wire out_valid;
    reg out_ready;
    wire [7:0] out_prob;

    wire busy;

    // Test data
    reg signed [7:0] test_scores [0:127];
    reg [7:0] received_probs [0:127];

    integer i;
    integer output_count;

    //========================================
    // DUT INSTANTIATION
    //========================================

    softermax DUT (
        .clk(clk),
        .rst(rst),

        .in_valid(in_valid),
        .in_ready(in_ready),
        .in_score(in_score),

        .out_valid(out_valid),
        .out_ready(out_ready),
        .out_prob(out_prob),

        .busy(busy)
    );

    //========================================
    // CLOCK GENERATION
    // 200 MHz, 5 ns period
    //========================================

    initial begin
        clk = 0;
        forever #2.5 clk = ~clk;
    end

    //========================================
    // WAVEFORM DUMP
    //========================================

    initial begin
        $dumpfile("softermax.vcd");
        $dumpvars(0, tb_softermax);
    end

    //========================================
    // MAIN TEST
    //========================================

    initial begin

        rst = 1;

        in_valid = 0;
        in_score = 0;
        out_ready = 0;

        output_count = 0;

        // Reset
        repeat(5) @(negedge clk);
        rst = 0;

        $display("\n==============================");
        $display("     SOFTERMAX TESTBENCH");
        $display("==============================");

        //========================================
        // Generate 128 random signed inputs
        //========================================

        for (i = 0; i < 128; i = i + 1) begin
            test_scores[i] = $random;
        end

        // Print input values
        $display("\nINPUT SCORES:");

        for (i = 0; i < 128; i = i + 1) begin
            $write("%0d ", test_scores[i]);

            if ((i % 16) == 15)
                $write("\n");
        end

        //========================================
        // Send 128 inputs
        //========================================

        $display("\nSending inputs...");

        for (i = 0; i < 128; i = i + 1) begin

            @(negedge clk);

            while (in_ready !== 1'b1)
                @(negedge clk);

            in_valid = 1;
            in_score = test_scores[i];

            @(posedge clk);

        end

        @(negedge clk);

        in_valid = 0;
        in_score = 0;

        $display("All 128 inputs transmitted.");

        //========================================
        // Receive 128 outputs
        //========================================

        $display("\nOUTPUT PROBABILITIES:");

        output_count = 0;
        out_ready = 1;

        while (output_count < 128) begin

            @(posedge clk);

            if (out_valid && out_ready) begin

                received_probs[output_count] = out_prob;

                $display(
                    "Output[%0d] = %0d",
                    output_count,
                    out_prob
                );

                output_count = output_count + 1;

            end

        end

        //========================================
        // Display results
        //========================================

        @(negedge clk);

        $display("\n==============================");
        $display("TEST COMPLETED");
        $display("Inputs received  : 128");
        $display("Outputs received : %0d", output_count);
        $display("==============================");

        $finish;

    end

    //========================================
    // Timeout protection
    //========================================

    initial begin
        #100000;

        $display("ERROR: Simulation timeout!");

        $finish;
    end

endmodule
