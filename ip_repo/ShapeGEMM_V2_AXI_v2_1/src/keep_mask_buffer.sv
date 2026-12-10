`timescale 1ns/1ps
// One bit per causal/noncausal (query block, key block) pair.
module keep_mask_buffer (
    input  logic       clk,
    input  logic       rst,
    input  logic       clear_all,
    input  logic       wr_en,
    input  logic [5:0] wr_query,
    input  logic [5:0] wr_key,
    input  logic       wr_keep,
    input  logic [5:0] rd_query,
    input  logic [5:0] rd_key,
    output logic       rd_keep,
    input  logic [5:0] rd_row_query,
    output logic [63:0] rd_row,
    output logic       rd_row_ready,
    output logic [6:0] kept_block_count,
    input  logic       row_done,
    input  logic [5:0] done_query
);
    logic [63:0] rows [0:63];
    logic [63:0] row_valid;
    integer i;
    always_ff @(posedge clk) begin
        if (rst || clear_all) begin
            for (i=0; i<64; i=i+1) rows[i] <= '0;
            row_valid <= '0;
        end else if (wr_en) begin
            rows[wr_query][wr_key] <= wr_keep;
        end
        if (!rst && !clear_all && row_done) row_valid[done_query] <= 1'b1;
    end
    always_comb begin
        rd_row_ready = row_valid[rd_row_query];
        rd_keep = row_valid[rd_query] && rows[rd_query][rd_key];
        rd_row = rd_row_ready ? rows[rd_row_query] : '0;
        kept_block_count = '0;
        for (integer b=0;b<64;b=b+1) kept_block_count = kept_block_count + rd_row[b];
    end
endmodule
