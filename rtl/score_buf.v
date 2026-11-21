`timescale 1ns/1ps
// ============================================================================
// score_buf : 128 x 8-bit score buffer (spec section 10, decision D4)
//
// Pass 1 writes each Q6.2 score at its key index; pass 2 reads them back in
// order, one per cycle. All storage is flip-flops (no SRAM in the 65 nm kit).
// The entries have no reset: nothing reads an entry before it is written,
// and flops without reset are smaller.
// Read data is registered: rdata is valid the cycle after re.
// ============================================================================
module score_buf (
    input  wire       clk,
    input  wire       we,
    input  wire [6:0] waddr,
    input  wire [7:0] wdata,
    input  wire       re,
    input  wire [6:0] raddr,
    output reg  [7:0] rdata
);

    reg [7:0] mem [0:127];

    always @(posedge clk) begin
        if (we) mem[waddr] <= wdata;
        if (re) rdata      <= mem[raddr];
    end

endmodule
