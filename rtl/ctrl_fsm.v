`timescale 1ns/1ps
// ============================================================================
// ctrl_fsm : row controller (spec sections 6 and 11)
//
// States, in order:
//   IDLE   (in_ready = 1) wait for the first query beat; key beats are dropped
//   LOAD_Q (in_ready = 1) pass 8 query beats to the dot-product unit
//   KEYS   (in_ready = 1) pass key beats; each score goes to the buffer and to
//                         Softermax pass 1; row_last ends the stream
//   DRAIN  (in_ready = 0) wait DRAIN_CYCLES for the last score to come out
//   RECIP  (in_ready = 0) Softermax computes the reciprocal
//   OUTPUT (in_ready = 0) read the buffer in key order; Softermax pass 2
//                         returns one probability per cycle; then IDLE
//
// Errors never hang the core; each finishes the row and sets flag_len:
//   - more than 128 keys: extra scores are dropped
//   - row_last not on beat 7 of a key: the partial key is dropped
//   - row_last with no complete key: no outputs, straight back to IDLE
//   - a query beat during KEYS: the row is discarded and a new row starts
//     with this beat. Scores still in flight from the old row arrive within
//     6 cycles, while the new row is still in LOAD_Q (8 beats), so they are
//     ignored without flushing the dot-product unit.
//   - a key beat during LOAD_Q: dropped
// Flags clear on the first beat of each query and hold until the next one.
// ============================================================================
module ctrl_fsm #(
    parameter integer DRAIN_CYCLES = 14   // last score arrives 6 cycles after the
                                          // last beat; +8 gives Softermax time to
                                          // finish its last pass-1 update
) (
    input  wire       clk,
    input  wire       rst_n,
    // input stream
    input  wire       in_valid,
    output wire       in_ready,
    input  wire       load_query,
    input  wire       row_last,
    // to and from the dot-product unit
    output wire       beat_valid,
    output wire       is_query,
    input  wire       score_valid,
    input  wire       score_nan,
    input  wire       score_sat,
    // score buffer
    output wire       buf_we,
    output wire [6:0] buf_waddr,
    output wire       buf_re,
    output wire [6:0] buf_raddr,
    // Softermax engine
    output reg        sm_clear,
    output wire       sm_s_valid,
    output reg        sm_fin_start,
    input  wire       sm_fin_done,
    output reg        sm_p_valid,
    input  wire       sm_o_valid,
    // outputs
    output wire       out_valid,
    output wire       out_last,
    output reg        flag_nan,
    output reg        flag_sat,
    output reg        flag_len
);

    localparam [2:0] IDLE = 3'd0, LOAD_Q = 3'd1, KEYS = 3'd2,
                     DRAIN = 3'd3, RECIP = 3'd4, OUTPUT = 3'd5;

    localparam integer DRAIN_LAST_I = DRAIN_CYCLES - 1;
    localparam [3:0]   DRAIN_LAST   = DRAIN_LAST_I[3:0];

    reg [2:0] state;
    reg [2:0] beat_cnt;     // position of the next beat within its vector
    reg [7:0] n_scores;     // scores stored this row, 0 to 128
    reg [3:0] drain_cnt;
    reg [7:0] rd_cnt;       // buffer reads issued in OUTPUT
    reg [7:0] out_cnt;      // probabilities sent in OUTPUT

    // ---------------------------------------------------------------------
    // Input handshake and beat routing
    // ---------------------------------------------------------------------
    assign in_ready = (state == IDLE) || (state == LOAD_Q) || (state == KEYS);
    wire acc = in_valid & in_ready;

    wire start_row = acc &  load_query & ((state == IDLE) || (state == KEYS));
    wire q_beat    = acc &  load_query & (state == LOAD_Q);
    wire k_beat    = acc & ~load_query & (state == KEYS);
    wire bad_beat  = acc & ~load_query & (state == LOAD_Q);

    assign beat_valid = start_row | q_beat | k_beat;
    assign is_query   = load_query;

    // ---------------------------------------------------------------------
    // Scores: store the first 128, drop the rest
    // ---------------------------------------------------------------------
    wire take_score = score_valid & ~start_row & ((state == KEYS) || (state == DRAIN));
    wire store      = take_score & (n_scores < 8'd128);
    wire overflow   = take_score & (n_scores == 8'd128);

    assign buf_we     = store;
    assign buf_waddr  = n_scores[6:0];
    assign sm_s_valid = store;

    // ---------------------------------------------------------------------
    // Output: read the buffer in order, count what comes back
    // ---------------------------------------------------------------------
    assign buf_re    = (state == OUTPUT) && (rd_cnt < n_scores);
    assign buf_raddr = rd_cnt[6:0];
    assign out_valid = sm_o_valid && (state == OUTPUT);
    assign out_last  = out_valid && (out_cnt == n_scores - 8'd1);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= IDLE;
            beat_cnt     <= 3'd0;
            n_scores     <= 8'd0;
            drain_cnt    <= 4'd0;
            rd_cnt       <= 8'd0;
            out_cnt      <= 8'd0;
            sm_clear     <= 1'b0;
            sm_fin_start <= 1'b0;
            sm_p_valid   <= 1'b0;
            flag_nan     <= 1'b0;
            flag_sat     <= 1'b0;
            flag_len     <= 1'b0;
        end else begin
            sm_clear     <= start_row;
            sm_fin_start <= 1'b0;
            sm_p_valid   <= buf_re;

            if (store) begin
                n_scores <= n_scores + 8'd1;
                flag_nan <= flag_nan | score_nan;
                flag_sat <= flag_sat | score_sat;
            end
            if (overflow || bad_beat) flag_len <= 1'b1;

            if (start_row) begin
                // the first query beat of a new row (from IDLE, or an abort from KEYS)
                state    <= LOAD_Q;
                beat_cnt <= 3'd1;
                n_scores <= 8'd0;
                flag_nan <= 1'b0;
                flag_sat <= 1'b0;
                flag_len <= (state == KEYS);
            end else begin
                case (state)
                    LOAD_Q: if (q_beat) begin
                        beat_cnt <= beat_cnt + 3'd1;
                        if (beat_cnt == 3'd7) state <= KEYS;
                    end
                    KEYS: if (k_beat) begin
                        beat_cnt <= beat_cnt + 3'd1;
                        if (row_last) begin
                            if (beat_cnt != 3'd7) flag_len <= 1'b1;   // partial key
                            state     <= DRAIN;
                            drain_cnt <= 4'd0;
                        end
                    end
                    DRAIN: begin
                        drain_cnt <= drain_cnt + 4'd1;
                        if (drain_cnt == DRAIN_LAST) begin
                            if (n_scores == 8'd0) begin
                                flag_len <= 1'b1;                     // no complete key
                                state    <= IDLE;
                            end else begin
                                sm_fin_start <= 1'b1;
                                state        <= RECIP;
                            end
                        end
                    end
                    RECIP: if (sm_fin_done) begin
                        state   <= OUTPUT;
                        rd_cnt  <= 8'd0;
                        out_cnt <= 8'd0;
                    end
                    OUTPUT: begin
                        if (buf_re)    rd_cnt  <= rd_cnt + 8'd1;
                        if (out_valid) out_cnt <= out_cnt + 8'd1;
                        if (out_last)  state   <= IDLE;
                    end
                    default: ;   // IDLE: wait for a query beat
                endcase
            end
        end
    end

endmodule
