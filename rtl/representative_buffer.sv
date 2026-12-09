`timescale 1ns/1ps
module representative_buffer (
    input logic clk, rst, wr_en, wr_is_key,
    input logic [5:0] wr_addr,
    input logic [1:0] wr_segment,
    input logic [127:0] wr_codes,
    input logic [19:0] wr_scale,
    input logic clear_query_valid, clear_key_valid,
    input logic rd_en,
    input logic [5:0] rd_query_addr, rd_key_addr,
    input logic [1:0] rd_segment,
    output logic [127:0] rd_query_codes, rd_key_codes,
    output logic [19:0] rd_query_scale, rd_key_scale,
    output logic rd_valid,
    output logic [63:0] query_valid, key_valid
);
    (* ram_style = "block" *) logic [127:0] query_codes [0:255], key_codes [0:255];
    logic [19:0] query_scale [0:63], key_scale [0:63];
    logic [3:0] query_segments [0:63], key_segments [0:63];
    logic [3:0] written_segments, updated_segments;
    logic write_q, write_k;
    assign written_segments = wr_is_key ? key_segments[wr_addr] : query_segments[wr_addr];
    // Writing any segment of a complete vector starts a replacement.
    assign updated_segments = ((&written_segments) ? 4'b0 : written_segments) |
                              (4'b1 << wr_segment);
    assign write_q = !rst && !clear_query_valid && !clear_key_valid && wr_en && !wr_is_key;
    assign write_k = !rst && !clear_query_valid && !clear_key_valid && wr_en && wr_is_key;

    always_ff @(posedge clk) begin
        if (write_q) query_codes[{wr_addr,wr_segment}] <= wr_codes;
        if (write_k) key_codes[{wr_addr,wr_segment}] <= wr_codes;
        if (rd_en) begin
            rd_query_codes <= query_codes[{rd_query_addr,rd_segment}];
            rd_key_codes <= key_codes[{rd_key_addr,rd_segment}];
            rd_query_scale <= query_scale[rd_query_addr];
            rd_key_scale <= key_scale[rd_key_addr];
        end
        rd_valid <= !rst && rd_en && query_valid[rd_query_addr] && key_valid[rd_key_addr];

        if (rst || clear_query_valid) begin
            query_valid <= '0;
            for (int i=0; i<64; i++) query_segments[i] <= 0;
        end else if (write_q) begin
            query_segments[wr_addr] <= updated_segments;
            query_valid[wr_addr] <= &updated_segments;
            if (wr_segment == 3) query_scale[wr_addr] <= wr_scale;
        end

        if (rst || clear_key_valid) begin
            key_valid <= '0;
            for (int i=0; i<64; i++) key_segments[i] <= 0;
        end else if (write_k) begin
            key_segments[wr_addr] <= updated_segments;
            key_valid[wr_addr] <= &updated_segments;
            if (wr_segment == 3) key_scale[wr_addr] <= wr_scale;
        end
    end
endmodule
