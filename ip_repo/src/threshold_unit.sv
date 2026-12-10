`timescale 1ns/1ps
module threshold_unit (
    input logic clk, rst, in_valid,
    input logic signed [23:0] protected_0, protected_1, protected_2,
    input logic [14:0] lambda_q14,
    input logic signed [23:0] delta_q12,
    output logic out_valid,
    output logic signed [47:0] threshold_num
);
    logic [1:0] valid_pipe;
    logic signed [25:0] sum_scores, max_score;
    logic signed [23:0] max01;
    logic [14:0] lambda_hold;
    logic signed [23:0] delta_hold;
    logic signed [27:0] spread;
    logic signed [47:0] sum_term, lambda_term, delta_term;
    assign max01 = protected_0 > protected_1 ? protected_0 : protected_1;
    assign spread = (max_score * 28'sd3) - $signed(sum_scores);
    always_ff @(posedge clk) begin
        if (rst) begin
            valid_pipe <= 0;
            out_valid <= 0;
        end else begin
            valid_pipe <= {valid_pipe[0],in_valid};
            out_valid <= valid_pipe[1];
            if (in_valid) begin
                sum_scores <= $signed(protected_0) + $signed(protected_1) + $signed(protected_2);
                max_score <= $signed(max01 > protected_2 ? max01 : protected_2);
                lambda_hold <= lambda_q14;
                delta_hold <= delta_q12;
            end
            if (valid_pipe[0]) begin
                sum_term <= $signed(sum_scores) <<< 14;
                lambda_term <= $signed({1'b0,lambda_hold}) * spread;
                delta_term <= delta_hold * 48'sd49152;
            end
            if (valid_pipe[1]) threshold_num <= sum_term + lambda_term - delta_term;
        end
    end
endmodule
