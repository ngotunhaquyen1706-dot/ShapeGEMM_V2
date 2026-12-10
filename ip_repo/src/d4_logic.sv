`timescale 1ns/1ps
// Mandatory causal blocks: sink (0), previous (i-1), and diagonal (i).
module d4_logic (
    input  logic [5:0] query_block,
    input  logic [5:0] key_block,
    output logic       causal_valid,
    output logic       mandatory_keep,
    output logic       threshold_candidate
);
    always_comb begin
        causal_valid = (key_block <= query_block);
        mandatory_keep = causal_valid &&
            ((query_block < 6'd3) || (key_block == 6'd0) ||
             (key_block == query_block) ||
             ((query_block != 0) && (key_block == query_block - 1'b1)));
        threshold_candidate = causal_valid && !mandatory_keep;
    end
endmodule
