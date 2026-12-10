`timescale 1ns/1ps
module predictor_controller (
    input logic clk, rst, start,
    input logic [6:0] num_groups,
    input logic [14:0] lambda_q14,
    input logic signed [23:0] delta_q12,
    output logic dot_req,
    input logic dot_ready,
    output logic [5:0] dot_query, dot_key,
    input logic score_valid,
    input logic [11:0] score_tag,
    input logic signed [23:0] score_in,
    output logic mask_clear, mask_row_done,
    output logic [5:0] completed_query,
    output logic mask_wr_en,
    output logic [5:0] mask_query, mask_key,
    output logic mask_keep,
    output logic busy, done
);
    typedef enum logic [2:0] {IDLE, EARLY_KEEP, SCORE_ROW, NEXT_QUERY, FINISH} state_t;
    state_t state;
    logic [5:0] query_idx, early_key;
    logic [6:0] group_count, issue_idx;
    logic [5:0] prev_key, score_key;
    logic score_for_row, threshold_start, threshold_valid, threshold_ready;
    logic signed [23:0] score_0, score_prev, score_diag;
    logic signed [47:0] threshold;
    logic comparator_causal, comparator_mandatory;

    assign busy = state != IDLE;
    assign prev_key = query_idx - 6'd1;
    assign dot_query = query_idx;
    // The first three requests are independent. Optional requests wait only
    // for the row threshold; each accepted request can advance immediately.
    assign dot_req = state == SCORE_ROW && issue_idx <= {1'b0,query_idx}
                     && (issue_idx < 3 || threshold_ready || threshold_valid);
    always_comb begin
        case (issue_idx)
            7'd0: dot_key = 6'd0;
            7'd1: dot_key = prev_key;
            7'd2: dot_key = query_idx;
            default: dot_key = 6'(issue_idx - 7'd2);
        endcase
    end

    assign score_key = score_tag[5:0];
    assign score_for_row = state == SCORE_ROW && score_valid && score_tag[11:6] == query_idx;
    assign mask_clear = state == IDLE && start && num_groups != 0 && num_groups <= 64;
    assign mask_row_done = state == NEXT_QUERY;
    assign completed_query = query_idx;
    assign mask_wr_en = state == EARLY_KEEP || score_for_row;
    assign mask_query = query_idx;
    assign mask_key = state == EARLY_KEEP ? early_key : score_key;

    threshold_unit threshold_i(.clk, .rst, .in_valid(threshold_start),
      .out_valid(threshold_valid), .protected_0(score_0), .protected_1(score_prev),
      .protected_2(score_diag), .lambda_q14, .delta_q12, .threshold_num(threshold));
    d4_logic d4_i(.query_block(mask_query), .key_block(mask_key),
      .causal_valid(comparator_causal), .mandatory_keep(comparator_mandatory),
      .threshold_candidate());
    keep_comparator keep_i(.score(score_in), .threshold_num(threshold),
      .causal_valid(comparator_causal), .mandatory_keep(comparator_mandatory),
      .keep(mask_keep));

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            threshold_start <= 0;
            threshold_ready <= 0;
            done <= 0;
        end else begin
            done <= 0;
            threshold_start <= 0;
            case (state)
                IDLE: if (mask_clear) begin
                    group_count <= num_groups;
                    query_idx <= 0;
                    early_key <= 0;
                    state <= EARLY_KEEP;
                end
                EARLY_KEEP: begin
                    if (early_key == query_idx) state <= NEXT_QUERY;
                    else early_key <= early_key + 1'b1;
                end
                SCORE_ROW: begin
                    if (dot_req && dot_ready) issue_idx <= issue_idx + 1'b1;
                    if (threshold_valid) threshold_ready <= 1;
                    if (score_for_row) begin
                        if (score_key == 0) score_0 <= score_in;
                        else if (score_key == prev_key) score_prev <= score_in;
                        else if (score_key == query_idx) begin
                            score_diag <= score_in;
                            threshold_start <= 1;
                        end else if (score_key == query_idx - 6'd2) begin
                            // The dot and score pipelines retire in issue order.
                            // Publish only after this final optional mask write.
                            state <= NEXT_QUERY;
                        end
                    end
                end
                NEXT_QUERY: begin
                    if ({1'b0,query_idx} + 1'b1 >= group_count) state <= FINISH;
                    else begin
                        query_idx <= query_idx + 1'b1;
                        early_key <= 0;
                        issue_idx <= 0;
                        threshold_ready <= 0;
                        state <= query_idx < 2 ? EARLY_KEEP : SCORE_ROW;
                    end
                end
                FINISH: begin
                    state <= IDLE;
                    done <= 1;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
