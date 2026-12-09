`timescale 1ns/1ps
module score_reconstruction (
    input logic clk, rst, in_valid,
    input logic signed [20:0] dot_value,
    input logic [19:0] scale_q, scale_k,
    input logic [11:0] in_tag,
    output logic out_valid,
    output logic signed [23:0] score_value,
    output logic [11:0] out_tag
);
    logic [2:0] valid_pipe;
    logic [11:0] tag1, tag2, tag3;
    logic signed [40:0] scaled_q;
    logic [19:0] scale_k_d;
    logic signed [60:0] product;
    logic [60:0] magnitude, quotient;
    logic [38:0] rounded;
    logic negative;
    logic round_up;
    assign magnitude = product[60] ? $unsigned(-product) : $unsigned(product);
    assign quotient = magnitude >> 23;
    assign round_up = magnitude[22:0] > 23'h400000 ||
                     (magnitude[22:0] == 23'h400000 && quotient[0]);
    always_ff @(posedge clk) begin
        if (rst) begin
            valid_pipe <= 0;
            out_valid <= 0;
        end else begin
            valid_pipe <= {valid_pipe[1:0],in_valid};
            out_valid <= valid_pipe[2];
            if (in_valid) begin
                scaled_q <= dot_value * $signed({1'b0,scale_q});
                scale_k_d <= scale_k;
                tag1 <= in_tag;
            end
            if (valid_pipe[0]) begin
                product <= scaled_q * $signed({1'b0,scale_k_d});
                tag2 <= tag1;
            end
            if (valid_pipe[1]) begin
                rounded <= {1'b0,quotient[37:0]} + round_up;
                negative <= product[60];
                tag3 <= tag2;
            end
            if (valid_pipe[2]) begin
                if (!negative && rounded > 39'd8388607) score_value <= 24'sh7fffff;
                else if (negative && rounded >= 39'd8388608) score_value <= 24'sh800000;
                else score_value <= negative ? -$signed(rounded[23:0]) : $signed(rounded[23:0]);
                out_tag <= tag3;
            end
        end
    end
endmodule
