`timescale 1ns/1ps
module keep_comparator (
    input  logic signed [23:0] score,
    input  logic signed [47:0] threshold_num,
    input  logic              causal_valid,
    input  logic              mandatory_keep,
    output logic              keep
);
    logic signed [47:0] score_scaled;
    always_comb begin
        score_scaled = $signed({{24{score[23]}},score}) * 48'sd49152;
        keep = causal_valid && (mandatory_keep || (score_scaled >= threshold_num));
    end
endmodule
