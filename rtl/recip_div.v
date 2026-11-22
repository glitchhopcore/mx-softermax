`timescale 1ns/1ps
// ============================================================================
// recip_div : Rm = floor(2^30 / M), a 16-step restoring divider (decision D9)
//
// M is the normalized running sum, 1.0 <= M < 2.0 in UQ1.15 (32,768..65,535),
// so Rm = 1/M in UQ1.15 lies in 16,384..32,768 (0.5 to 1.0).
//
// Long division of 2^30 by M, one quotient bit per cycle. The top 15 dividend
// bits (2^30 >> 16 = 2^14) are smaller than M, so those quotient bits are 0
// and the remainder starts at 2^14. Each step: shift the remainder left one
// bit; if it is at least M, subtract M and record a 1.
//
// Timing: start (1 cycle, loads M) -> 16 busy cycles -> done pulses with Rm.
// Bit-exact with (1 << 30) // M in model/softermax.py.
// ============================================================================
module recip_div (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        clear,     // abandon a division in progress
    input  wire        start,     // 1-cycle pulse; M is sampled with it
    input  wire [15:0] M,
    output reg         done,      // 1-cycle pulse; Rm is valid from then on
    output reg  [15:0] Rm
);

    reg        busy;
    reg [3:0]  cnt;               // quotient bit being decided, 15 down to 0
    reg [15:0] rem;               // partial remainder, always < M after a step
    reg [15:0] m_r;
    reg [14:0] q;                 // quotient bits decided so far

    wire [16:0] rem2 = {rem, 1'b0};                 // remainder x 2
    wire        ge   = (rem2 >= {1'b0, m_r});        // does M fit?
    /* verilator lint_off UNUSEDSIGNAL */
    wire [16:0] rem3 = ge ? (rem2 - {1'b0, m_r}) : rem2;
    /* verilator lint_on UNUSEDSIGNAL */

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy <= 1'b0;
            done <= 1'b0;
            cnt  <= 4'd0;
        end else begin
            done <= 1'b0;
            if (clear) begin
                busy <= 1'b0;
            end else if (start) begin
                busy <= 1'b1;
                cnt  <= 4'd15;
            end else if (busy) begin
                cnt <= cnt - 4'd1;
                if (cnt == 4'd0) begin
                    busy <= 1'b0;
                    done <= 1'b1;
                end
            end
        end
    end

    always @(posedge clk) begin
        if (start) begin
            m_r <= M;
            rem <= 16'd16384;                        // 2^14
            q   <= 15'd0;
        end else if (busy) begin
            rem <= rem3[15:0];                       // < M, so bit 16 is always 0
            q   <= {q[13:0], ge};
            if (cnt == 4'd0) Rm <= {q, ge};
        end
    end

endmodule
