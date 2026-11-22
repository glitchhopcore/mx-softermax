`timescale 1ns/1ps
// ============================================================================
// softermax_engine (TEST STUB) : stood in for the real engine so the
// controller, buffer and top level could be tested first. NOT the real engine;
// kept as a reference for the interface.
//
// It honours the engine interface and timing contract (spec section 10):
//   clear      1-cycle pulse at the start of each row
//   s_valid/s  pass 1: one Q6.2 score, at least 8 cycles apart
//   fin_start  1-cycle pulse, at least 8 cycles after the last s_valid
//   fin_done   1-cycle pulse when the reciprocal is ready (here: 18 cycles,
//              about what the 16-step divider takes)
//   p_valid/p_s  pass 2: stored scores in key order, one per cycle, no gaps
//   o_valid/o_prob  one result per p_valid, same order, fixed latency, no gaps
//
// The stub's "probability" is the raw score byte delayed 4 cycles, so the
// testbench can check that every score reached the right output slot.
// ============================================================================
module softermax_engine (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       clear,
    input  wire       s_valid,
    input  wire [7:0] s,
    input  wire       fin_start,
    output wire       fin_done,
    input  wire       p_valid,
    input  wire [7:0] p_s,
    output wire       o_valid,
    output wire [7:0] o_prob
);

    localparam integer RECIP_CYCLES = 18;
    localparam integer P2_LATENCY   = 4;

    reg [RECIP_CYCLES-1:0] fin_sr;
    reg [P2_LATENCY-1:0]   v_sr;
    reg [7:0]              d_sr [0:P2_LATENCY-1];
    integer i;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fin_sr <= {RECIP_CYCLES{1'b0}};
            v_sr   <= {P2_LATENCY{1'b0}};
        end else begin
            fin_sr <= {fin_sr[RECIP_CYCLES-2:0], fin_start & ~clear};
            v_sr   <= {v_sr[P2_LATENCY-2:0], p_valid};
        end
    end

    always @(posedge clk) begin
        d_sr[0] <= p_s;
        for (i = 1; i < P2_LATENCY; i = i + 1) d_sr[i] <= d_sr[i-1];
    end

    assign fin_done = fin_sr[RECIP_CYCLES-1];
    assign o_valid  = v_sr[P2_LATENCY-1];
    assign o_prob   = d_sr[P2_LATENCY-1];

endmodule
