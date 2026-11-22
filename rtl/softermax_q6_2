module softermax_q6_2 (
    input  logic clk,
    input  logic rst,

    // Input score interface: Signed Q6.2 (-32.0 to +31.75)
    input  logic in_valid,
    output logic in_ready,
    input  logic signed [7:0] in_score,

    // Output probability interface: UQ1.7 (128 = 1.0)
    output logic out_valid,
    input  logic out_ready,
    output logic [7:0] out_prob,

    output logic busy
);

    parameter N = 128;

    localparam IDLE   = 1'b0;
    localparam OUTPUT = 1'b1;

    logic state;

    logic signed [7:0] score_mem [0:N-1];
    logic [6:0] input_count;
    logic [6:0] output_count;

    logic signed [7:0] max_score; // Stored in Q6.2
    logic [22:0] sum_exp;         // Stored in UQ8.15 (1.0 = 32768)

    //==================================================
    // 4-Entry Fractional Power-of-2 LUT (UQ1.15)
    // Computes 32768 * 2^(-frac / 4) for frac = 0, 1, 2, 3
    //==================================================
    function automatic logic [16:0] frac_exp2_lut;
        input logic [1:0] frac;
        begin
            case (frac)
                2'b00: frac_exp2_lut = 17'd32768; // 2^(0.00) * 32768
                2'b01: frac_exp2_lut = 17'd27554; // 2^(-0.25) * 32768
                2'b10: frac_exp2_lut = 17'd23170; // 2^(-0.50) * 32768
                2'b11: frac_exp2_lut = 17'd19484; // 2^(-0.75) * 32768
            endcase
        end
    endfunction

    //==================================================
    // Full Q6.2 Exponential Function: 32768 * 2^(-diff / 4)
    // diff is unsigned Q6.2 (0 to 255 -> 0.0 to 63.75)
    //==================================================
    function automatic logic [16:0] exp2_q6_2;
        input logic [8:0] diff;
        logic [6:0] int_shift;
        begin
            int_shift = diff[8:2]; // Integer part: floor(diff / 4)
            if (int_shift >= 16)
                exp2_q6_2 = 17'd0;
            else
                exp2_q6_2 = frac_exp2_lut(diff[1:0]) >> int_shift;
        end
    endfunction

    //==================================================
    // Combinational Online Sum Update (IDLE State)
    //==================================================
    logic signed [8:0] max_delta_signed;
    logic signed [8:0] score_diff_signed;
    logic [39:0]       scaled_old_sum;
    logic [6:0]        delta_int_shift;
    logic [22:0]       next_sum_exp;

    always @(*) begin
        max_delta_signed  = {in_score[7], in_score} - {max_score[7], max_score};
        score_diff_signed = {max_score[7], max_score} - {in_score[7], in_score};

        // Multiply sum_exp by 2^(-frac/4) in UQ1.15, then shift right by (15 + int_part)
        delta_int_shift = max_delta_signed[8:2];
        scaled_old_sum  = sum_exp * frac_exp2_lut(max_delta_signed[1:0]);

        if (input_count == 0) begin
            next_sum_exp = 23'd32768;
        end
        else if (in_score > max_score) begin
            if (delta_int_shift >= 23)
                next_sum_exp = 23'd32768;
            else
                next_sum_exp = (scaled_old_sum >> (5'd15 + delta_int_shift)) + 23'd32768;
        end
        else begin
            next_sum_exp = sum_exp + {6'd0, exp2_q6_2(score_diff_signed[8:0])};
        end
    end

    //==================================================
    // Combinational Exponential & Normalization (OUTPUT)
    //==================================================
    logic signed [8:0] out_diff_signed;
    logic [16:0] out_exp;
    logic [24:0] numerator;
    logic [24:0] rounded_numerator;
    logic [24:0] quotient;

    always @(*) begin
        out_diff_signed   = {max_score[7], max_score} - {score_mem[output_count][7], score_mem[output_count]};
        out_exp           = exp2_q6_2(out_diff_signed[8:0]);

        // UQ1.7 output (use << 8 and saturate at 255 if UQ0.8 is desired)
        numerator         = {8'b0, out_exp} << 7;
        rounded_numerator = numerator + (sum_exp >> 1);

        if (sum_exp != 0)
            quotient = rounded_numerator / sum_exp;
        else
            quotient = 25'd0;
    end

    //==================================================
    // Interface Signals
    //==================================================
    always @(*) begin
        in_ready  = (state == IDLE);
        busy      = (state != IDLE);
        out_valid = (state == OUTPUT);
        out_prob  = (state == OUTPUT) ? quotient[7:0] : 8'd0;
    end

    //==================================================
    // Main Sequential Logic
    //==================================================
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state        <= IDLE;
            input_count  <= 7'd0;
            output_count <= 7'd0;
            max_score    <= -8'sd128; // -32.0 in Q6.2
            sum_exp      <= 23'd0;
        end
        else begin
            case (state)
                IDLE: begin
                    if (in_valid && in_ready) begin
                        score_mem[input_count] <= in_score;
                        sum_exp                <= next_sum_exp;

                        if (input_count == 0 || in_score > max_score)
                            max_score <= in_score;

                        if (input_count == N - 1) begin
                            input_count  <= 7'd0;
                            output_count <= 7'd0;
                            state        <= OUTPUT;
                        end
                        else begin
                            input_count <= input_count + 1'b1;
                        end
                    end
                end

                OUTPUT: begin
                    if (out_valid && out_ready) begin
                        if (output_count == N - 1) begin
                            output_count <= 7'd0;
                            state        <= IDLE;
                        end
                        else begin
                            output_count <= output_count + 1'b1;
                        end
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
