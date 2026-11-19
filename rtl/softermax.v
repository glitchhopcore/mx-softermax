module softermax (
    input  logic clk,
    input  logic rst,

    // Input score interface
    input  logic in_valid,
    output logic in_ready,
    input  logic signed [7:0] in_score,

    // Output probability interface
    output logic out_valid,
    input  logic out_ready,
    output logic [7:0] out_prob,

    output logic busy
);

    //==================================================
    // Parameters
    //==================================================

    parameter N = 128;

    //==================================================
    // FSM states
    //==================================================

    localparam IDLE   = 2'b00;
    localparam EXP    = 2'b01;
    localparam OUTPUT = 2'b10;

    logic [1:0] state;

    //==================================================
    // Memories
    //==================================================

    logic signed [7:0] score_mem [0:N-1];

    // Exponential values stored as 2^15 * 2^(score-max)
    // 17 bits required to represent 32768 exactly

    logic [16:0] exp_mem [0:N-1];

    //==================================================
    // Counters
    //==================================================

    logic [6:0] input_count;
    logic [6:0] exp_count;
    logic [6:0] output_count;

    //==================================================
    // Maximum score
    //==================================================

    logic signed [7:0] max_score;

    //==================================================
    // Exponential sum
    //
    // Maximum sum:
    // 128 * 32768 = 4194304
    //
    // 23 bits sufficient
    //==================================================

    logic [22:0] sum_exp;

    //==================================================
    // Exponential calculation
    //==================================================

    logic signed [8:0] diff_signed;

    logic [8:0] diff_unsigned;

    logic [16:0] exp_result;

    //==================================================
    // Normalization
    //==================================================

    logic [24:0] numerator;

    logic [24:0] rounded_numerator;

    logic [24:0] quotient;

    //==================================================
    // Integer exponential function
    //
    // exp_result = 32768 * 2^(score - max_score)
    //
    // difference = max_score - score
    //
    // Since difference is integer, exponential is
    // implemented using a right shift.
    //==================================================

    function automatic logic [16:0] exp2_integer;

        input logic [8:0] difference;

        begin

            if (difference >= 16)

                exp2_integer = 17'd0;

            else

                exp2_integer = 17'd32768 >> difference;

        end

    endfunction

    //==================================================
    // Difference calculation
    //
    // max_score - score
    // Range: 0 to 255
    //==================================================

    always@(*)begin

        diff_signed =
            {max_score[7], max_score}
            -
            {score_mem[exp_count][7],
             score_mem[exp_count]};

        diff_unsigned = diff_signed[8:0];

        exp_result = exp2_integer(diff_unsigned);

    end

    //==================================================
    // Normalization calculation
    //
    // Q0.7 probability:
    //
    // probability = (exp / sum) * 128
    //
    // Rounded using:
    //
    // (numerator + sum/2) / sum
    //==================================================

    always@(*) begin

        numerator =
            {8'b0, exp_mem[output_count]} << 7;

        rounded_numerator =
            numerator + (sum_exp >> 1);

        if (sum_exp != 0)

            quotient = rounded_numerator / sum_exp;

        else

            quotient = 25'd0;

    end

    //==================================================
    // Interface signals
    //==================================================

    always@(*) begin

        in_ready = (state == IDLE);

        busy = (state != IDLE);

        out_valid = (state == OUTPUT);

        out_prob = 8'd0;

        if (state == OUTPUT)

            out_prob = quotient[7:0];

    end

    //==================================================
    // Main sequential logic
    //==================================================

    always@(posedge clk or posedge rst) begin

        if (rst) begin

            state        <= IDLE;

            input_count  <= 0;
            exp_count    <= 0;
            output_count <= 0;

            max_score    <= -8'sd128;

            sum_exp      <= 0;

        end

        else begin

            case (state)

                //======================================
                // IDLE
                // Capture 128 signed scores
                //======================================

                IDLE: begin

                    if (in_valid && in_ready) begin

                        score_mem[input_count] <= in_score;

                        // First score initializes maximum

                        if (input_count == 0)

                            max_score <= in_score;

                        // Update maximum

                        else if (in_score > max_score)

                            max_score <= in_score;

                        // Last input score

                        if (input_count == 127) begin

                            input_count <= 0;

                            exp_count <= 0;

                            sum_exp <= 0;

                            state <= EXP;

                        end

                        else begin

                            input_count <= input_count + 1'b1;

                        end

                    end

                end


                //======================================
                // EXP
                // Calculate exponentials and accumulate
                //======================================

                EXP: begin

                    exp_mem[exp_count] <= exp_result;

                    sum_exp <= sum_exp + exp_result;

                    // All 128 exponential values processed

                    if (exp_count == 127) begin

                        output_count <= 0;

                        state <= OUTPUT;

                    end

                    else begin

                        exp_count <= exp_count + 1'b1;

                    end

                end


                //======================================
                // OUTPUT
                // Output normalized probabilities
                //======================================

                OUTPUT: begin

                    if (out_valid && out_ready) begin

                        // Last probability

                        if (output_count == 127) begin

                            output_count <= 0;

                            state <= IDLE;

                        end

                        else begin

                            output_count <= output_count + 1'b1;

                        end

                    end

                end


                //======================================
                // Default
                //======================================

                default: begin

                    state <= IDLE;

                end

            endcase

        end

    end

endmodule
