`timescale 1ns/1ps
// Standalone predictor path: representative storage -> 16-lane dot -> score
// reconstruction -> policy controller -> KEEP mask storage.
module predictor_top (
    input logic coeff_table_valid,
    input logic coeff_wr_en,
    input logic [9:0] coeff_wr_addr,
    input logic [38:0] coeff_wr_data,
    input logic clk, rst, abort_job,
    input logic rep_wr_en, rep_wr_is_key,
    input logic [5:0] rep_wr_addr,
    input logic [1:0] rep_wr_segment,
    input logic [127:0] rep_wr_codes,
    output logic rep_wr_error,
    input logic [19:0] rep_wr_scale,
    input logic start,
    input logic [6:0] num_groups,
    input logic [1:0] profile,
    input logic [4:0] layer,
    input logic [3:0] head,
    output logic busy, done, config_valid,
    input logic [5:0] mask_rd_query, mask_rd_key,
    output logic mask_rd_keep,
    input logic [5:0] mask_rd_row_query,
    output logic [63:0] mask_rd_row,
    output logic mask_row_ready,
    output logic [6:0] kept_block_count,
    output logic rep_wr_ready,
    input logic clear_query_valid, clear_key_valid,
    output logic rep_clear_ready
);
    logic [14:0] lambda_q14;
    logic signed [23:0] delta_q12;
    logic coeff_valid, ids_valid, ctrl_busy, ctrl_rst, codes_valid;
    logic clear_accept, job_accept, rep_wr_accept;
    logic dot_req, dot_ready, dot_busy, dot_done, dot_accept;
    logic [5:0] dot_query, dot_key, ram_query, ram_key;
    logic [127:0] q_codes, k_codes;
    logic [1:0] segment;
    logic segment_req, segment_valid, score_valid;
    logic [11:0] active_tag, dot_tag, score_tag;
    logic [19:0] q_scale, k_scale;
    logic [19:0] q_scale_hold, k_scale_hold;
    logic signed [20:0] dot_value;
    logic signed [23:0] score_value;
    logic mask_wr_en, mask_keep;
    logic [5:0] mask_query, mask_key;
    logic mask_clear, mask_row_done;
    logic [5:0] completed_query;
    logic [63:0] query_seen, key_seen;
    logic reps_ready;


    always_comb begin
        reps_ready = (num_groups != 0) && (num_groups <= 64);
        for (integer n=0; n<64; n=n+1)
            if (n < num_groups && (!query_seen[n] || !key_seen[n])) reps_ready = 1'b0;
    end
    // Clear and write requests transfer on a rising edge with ready high.
    // Reset > clear > valid start > write. Busy blocks all three requests.
    assign ctrl_rst = rst || abort_job;
    assign busy = ctrl_busy || coeff_valid;
    assign ids_valid = profile < 3 && layer < 24 && head < 14;
    always_comb begin
        codes_valid = 1'b1;
        for (int i=0; i<16; i++)
            if (rep_wr_codes[8*i +: 8] == 8'h80) codes_valid = 1'b0;
    end
    assign rep_clear_ready = !ctrl_rst && !busy;
    assign clear_accept = rep_clear_ready && (clear_query_valid || clear_key_valid);
    assign config_valid = coeff_table_valid && rep_clear_ready && !clear_accept && ids_valid && reps_ready;
    assign job_accept = start && config_valid;
    assign rep_wr_ready = rep_clear_ready && !clear_accept && !job_accept;
    assign rep_wr_error = rep_wr_en && rep_wr_ready && !codes_valid;
    assign rep_wr_accept = rep_wr_en && rep_wr_ready && codes_valid;
    assign dot_accept = dot_req && dot_ready;
    assign {ram_query,ram_key} = dot_accept ? {dot_query,dot_key} : active_tag;

    representative_buffer reps (
        .clk, .rst, .wr_en(rep_wr_accept), .wr_is_key(rep_wr_is_key),
        .clear_query_valid(clear_accept && clear_query_valid),
        .clear_key_valid(clear_accept && clear_key_valid),
        .wr_addr(rep_wr_addr), .wr_segment(rep_wr_segment), .wr_codes(rep_wr_codes), .wr_scale(rep_wr_scale),
        .rd_en(segment_req), .rd_segment(segment), .rd_valid(segment_valid),
        .rd_query_addr(ram_query), .rd_key_addr(ram_key),
        .rd_query_codes(q_codes), .rd_query_scale(q_scale),
        .rd_key_codes(k_codes), .rd_key_scale(k_scale),
        .query_valid(query_seen), .key_valid(key_seen)
    );
    logic [6:0] job_groups;
    always_ff @(posedge clk) begin
        if (job_accept) job_groups <= num_groups;
        if (dot_accept) active_tag <= {dot_query,dot_key};
        if (segment_valid) begin
            // This synchronous response belongs to the previously accepted
            // request, even while issuing the next vector's segment zero.
            dot_tag <= active_tag;
            q_scale_hold <= q_scale;
            k_scale_hold <= k_scale;
        end
    end
    coefficient_ram coefficients (
        .wr_en(coeff_wr_en), .wr_addr(coeff_wr_addr), .wr_data(coeff_wr_data),
        .clk, .rst(ctrl_rst), .rd_en(job_accept), .profile, .layer, .head,
        .valid(coeff_valid), .lambda_q14, .delta_q12
    );
    predictor_controller controller (
        .clk, .rst(ctrl_rst), .start(coeff_valid), .num_groups(job_groups), .dot_ready,
        .lambda_q14, .delta_q12, .dot_req, .dot_query, .dot_key,
        .score_valid, .score_tag, .score_in(score_value),
        .mask_clear, .mask_row_done, .completed_query,
        .mask_wr_en, .mask_query, .mask_key, .mask_keep, .busy(ctrl_busy), .done
    );
    dot_product_engine dot_engine (
        .clk, .rst(ctrl_rst), .start(dot_accept), .query_codes(q_codes), .key_codes(k_codes),
        .rd_en(segment_req), .rd_segment(segment), .rd_valid(segment_valid),
        .result_ready(1'b1), .busy(dot_busy), .start_ready(dot_ready),
        .done(dot_done), .dot_result(dot_value),
        .invalid_codes()
    );
    score_reconstruction score_unit (
        .clk, .rst(ctrl_rst), .in_valid(dot_done), .in_tag(dot_tag), .out_valid(score_valid),
        .out_tag(score_tag), .dot_value, .scale_q(q_scale_hold), .scale_k(k_scale_hold), .score_value
    );
    keep_mask_buffer mask_store (
        .clk, .rst(ctrl_rst), .clear_all(mask_clear), .wr_en(mask_wr_en), .wr_query(mask_query), .wr_key(mask_key),
        .wr_keep(mask_keep), .rd_query(mask_rd_query), .rd_key(mask_rd_key),
        .rd_keep(mask_rd_keep), .rd_row_query(mask_rd_row_query), .rd_row(mask_rd_row),
        .rd_row_ready(mask_row_ready), .kept_block_count,
        .row_done(mask_row_done), .done_query(completed_query)
    );
endmodule
