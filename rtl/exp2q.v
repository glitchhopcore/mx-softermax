`timescale 1ns/1ps
// ============================================================================
// exp2q : 2^(d/4) in UQ1.15 for d <= 0 (spec section 10, "Shared exp2 unit")
//
// d is in quarters (the Q6.2 step), so d = 4q + r with r = d[1:0]:
//   2^(d/4) = 2^(r/4) * 2^q = LUT[r] >> -q      (truncated; 0 once -q >= 16)
// One 4-entry table and one right shifter. Purely combinational.
// Bit-exact with exp2q() in model/softermax.py.
// ============================================================================
module exp2q (
    input  wire signed [9:0]  d,     // -256 to 0
    output wire        [15:0] e      // UQ1.15
);

    wire signed [9:0] q  = d >>> 2;      // floor(d / 4): -64 to 0
    /* verilator lint_off UNUSEDSIGNAL */
    wire signed [9:0] nq = -q;           // 0 to 64: the top 3 bits are always 0
    /* verilator lint_on UNUSEDSIGNAL */
    wire        [6:0] sh = nq[6:0];
    wire        [1:0] r  = d[1:0];

    reg [15:0] lut;
    always @* begin
        case (r)
            2'd0:    lut = 16'd32768;    // 2^0    = 1.000000
            2'd1:    lut = 16'd38968;    // 2^0.25 = 1.189207
            2'd2:    lut = 16'd46341;    // 2^0.5  = 1.414214
            default: lut = 16'd55109;    // 2^0.75 = 1.681793
        endcase
    end

    assign e = (sh >= 7'd16) ? 16'd0 : (lut >> sh[3:0]);

endmodule
