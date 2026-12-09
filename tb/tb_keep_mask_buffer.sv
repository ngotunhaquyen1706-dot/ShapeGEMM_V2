`timescale 1ns/1ps
module tb_keep_mask_buffer;
    logic clk=0;
    always #5 clk=~clk;
    logic rst, wr_en, wr_keep;
    logic [5:0] wr_query, wr_key, rd_query, rd_key;
    logic rd_keep;
    logic clear_all=0, row_done=0;
    logic [5:0] rd_row_query=0, done_query=0;
    logic [63:0] rd_row;
    logic rd_row_ready;
    logic [6:0] kept_block_count;
    keep_mask_buffer dut (.*);
    task automatic write_bit(input logic [5:0] q, input logic [5:0] k, input logic v);
        @(negedge clk); wr_en=1; wr_query=q; wr_key=k; wr_keep=v;
        @(negedge clk); wr_en=0;
    endtask
    initial begin
        rst=1; wr_en=0; wr_keep=0; wr_query=0; wr_key=0; rd_query=0; rd_key=0;
        repeat(2) @(negedge clk); rst=0;
        write_bit(63,62,1); write_bit(63,1,1); write_bit(63,62,0);
        rd_query=63; rd_key=1; rd_row_query=63;
        #1; if ({rd_keep,rd_row_ready,rd_row,kept_block_count} !== '0)
            $fatal(1,"partial row exposed");
        @(negedge clk); row_done=1; done_query=63;
        @(negedge clk); row_done=0;
        #1; if (!rd_row_ready || rd_row !== 64'h2 || kept_block_count !== 7'd1)
            $fatal(1,"completed row mismatch");
        rd_query=63; rd_key=1; #1; if (!rd_keep) $fatal(1,"mask set/read failed");
        rd_key=62; #1; if (rd_keep) $fatal(1,"mask clear failed");
        rd_key=0; #1; if (rd_keep) $fatal(1,"mask default failed");
        @(negedge clk); clear_all=1; row_done=1;
        @(negedge clk); clear_all=0; row_done=0; #1;
        if (rd_row_ready || rd_row !== 0) $fatal(1,"clear must take priority over row_done");
        for (int k=0; k<64; k++) write_bit(63,6'(k),1);
        @(negedge clk); row_done=1;
        @(negedge clk); row_done=0; #1;
        if (!rd_row_ready || rd_row !== '1 || kept_block_count !== 7'd64)
            $fatal(1,"full-width row count mismatch");
        $display("PASS: keep_mask_buffer self-check");
        $finish;
    end
endmodule
