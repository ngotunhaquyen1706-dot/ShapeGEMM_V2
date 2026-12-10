`timescale 1ns/1ps
// Enumerate KEEP keys in causal order, retaining one row for QK and AV.
module shapegemm_sparse_scheduler (
    input logic clk,
    input logic clear, scan,
    input logic [5:0] query_block,
    input logic [63:0] keep_mask,
    input logic [5:0] tile,
    output logic [5:0] key_block,
    output logic scan_done,
    output logic [6:0] tile_count
);
    logic [5:0] key;
    logic [5:0] keys [0:63];

    assign scan_done = scan && key == query_block;
    assign key_block = keys[tile];

    always_ff @(posedge clk) begin
        if (clear) begin
            key <= 0;
            tile_count <= 0;
        end else if (scan) begin
            if (keep_mask[key]) begin
                keys[tile_count[5:0]] <= key;
                tile_count <= tile_count + 1'b1;
            end
            key <= key + 1'b1;
        end
    end
endmodule
