`timescale 1ns/1ps
// ============================================================================
// mxattn_top : MX attention-score core, top level (spec section 5)
//
// 92 signal pins: 78 in, 14 out. Single clock.
// rst_n is asserted asynchronously and released through a 2-flop
// synchronizer, so every flop leaves reset on the same clock edge.
//
//   in_* --> ctrl_fsm --> mx_dot_unit --score--> score_buf --> softermax_engine
//                 \__________ sequencing, flags, out_last ___________/
//
// softermax_engine is Person B's block; its ports are fixed here (spec
// section 10, "Engine interface"). tb/softermax_engine_stub.v stands in for
// it until the real engine is ready.
// ============================================================================
module mxattn_top (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        in_valid,
    output wire        in_ready,
    input  wire [63:0] in_data,
    input  wire [7:0]  scale_in,
    input  wire        load_query,
    input  wire        row_last,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire        fmt_sel,      // reserved for E4M3 (future work); ignored
    /* verilator lint_on UNUSEDSIGNAL */
    output wire        out_valid,
    output wire [7:0]  out_prob,
    output wire        out_last,
    output wire        flag_nan,
    output wire        flag_sat,
    output wire        flag_len
);

    // ---------------------------------------------------------------------
    // Reset synchronizer: asynchronous assert, synchronous release
    // ---------------------------------------------------------------------
    reg [1:0] rst_sync;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) rst_sync <= 2'b00;
        else        rst_sync <= {rst_sync[0], 1'b1};
    end
    wire rst_n_i = rst_sync[1];

    // ---------------------------------------------------------------------
    // Wires between the blocks
    // ---------------------------------------------------------------------
    wire              beat_valid, is_query;
    wire              score_valid, score_nan, score_sat;
    wire signed [7:0] score;
    wire              buf_we, buf_re;
    wire [6:0]        buf_waddr, buf_raddr;
    wire [7:0]        buf_rdata;
    wire              sm_clear, sm_s_valid, sm_fin_start, sm_fin_done;
    wire              sm_p_valid, sm_o_valid;
    wire [7:0]        sm_o_prob;

    ctrl_fsm u_ctrl (
        .clk(clk), .rst_n(rst_n_i),
        .in_valid(in_valid), .in_ready(in_ready),
        .load_query(load_query), .row_last(row_last),
        .beat_valid(beat_valid), .is_query(is_query),
        .score_valid(score_valid), .score_nan(score_nan), .score_sat(score_sat),
        .buf_we(buf_we), .buf_waddr(buf_waddr), .buf_re(buf_re), .buf_raddr(buf_raddr),
        .sm_clear(sm_clear), .sm_s_valid(sm_s_valid), .sm_fin_start(sm_fin_start),
        .sm_fin_done(sm_fin_done), .sm_p_valid(sm_p_valid), .sm_o_valid(sm_o_valid),
        .out_valid(out_valid), .out_last(out_last),
        .flag_nan(flag_nan), .flag_sat(flag_sat), .flag_len(flag_len)
    );

    mx_dot_unit u_dot (
        .clk(clk), .rst_n(rst_n_i),
        .clr(1'b0),                    // not needed: ctrl_fsm ignores stale scores
        .beat_valid(beat_valid), .is_query(is_query),
        .beat_data(in_data), .scale_in(scale_in),
        .score_valid(score_valid), .score(score),
        .score_nan(score_nan), .score_sat(score_sat)
    );

    score_buf u_buf (
        .clk(clk),
        .we(buf_we), .waddr(buf_waddr), .wdata(score),
        .re(buf_re), .raddr(buf_raddr), .rdata(buf_rdata)
    );

    softermax_engine u_sm (
        .clk(clk), .rst_n(rst_n_i),
        .clear(sm_clear),
        .s_valid(sm_s_valid), .s(score),
        .fin_start(sm_fin_start), .fin_done(sm_fin_done),
        .p_valid(sm_p_valid), .p_s(buf_rdata),
        .o_valid(sm_o_valid), .o_prob(sm_o_prob)
    );

    // D7: a NaN anywhere in the row forces every output to 0
    assign out_prob = flag_nan ? 8'd0 : sm_o_prob;

endmodule
