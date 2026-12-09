`timescale 1ns/1ps
module tb_representative_buffer;
    logic clk=0, rst=1, wr_en=0, wr_is_key=0;
    always #5 clk=~clk;
    logic [5:0] wr_addr=7, rd_query_addr=7, rd_key_addr=7;
    logic [1:0] wr_segment, rd_segment;
    logic [127:0] wr_codes, rd_query_codes, rd_key_codes;
    logic [19:0] wr_scale, rd_query_scale, rd_key_scale;
    logic clear_query_valid=0, clear_key_valid=0;
    logic rd_en=0, rd_valid;
    logic [63:0] query_valid,key_valid;
    logic [511:0] codes;
    representative_buffer dut (.*);

    task automatic write_segment(input bit key, input int seg);
        wr_en=1; wr_is_key=key; wr_segment=2'(seg);
        wr_scale=key ? 20'h54321 : 20'habcde;
        wr_codes=key ? ~codes[128*seg+:128] : codes[128*seg+:128];
        @(negedge clk);
        wr_en=0;
    endtask
    initial begin
        for(int i=0;i<64;i++) codes[8*i+:8]=8'((i%2) ? -i : i);
        repeat(2) @(negedge clk);
        rst=0;
        for(int i=0;i<3;i++) begin
            write_segment(0,i);
            if(query_valid) $fatal(1,"incomplete vector valid");
        end
        write_segment(0,3);
        for(int i=3;i>=0;i--) write_segment(1,i);
        if(query_valid!==64'h80 || key_valid!==64'h80) $fatal(1,"commit maps");
        for(int i=0;i<4;i++) begin
            rd_segment=2'(i);
            rd_en=1;
            @(negedge clk);
            if(!rd_valid || rd_query_codes!==codes[128*i+:128] ||
               rd_key_codes!==~codes[128*i+:128] || rd_query_scale!==20'habcde ||
               rd_key_scale!==20'h54321) $fatal(1,"segment read %0d",i);
        end
        write_segment(0,0);
        if(query_valid || !key_valid) $fatal(1,"rewrite invalidation");
        clear_query_valid=1;
        @(negedge clk);
        clear_query_valid=0;
        write_segment(0,1); write_segment(0,2); write_segment(0,3);
        @(negedge clk);
        if(rd_valid || query_valid || !key_valid) $fatal(1,"clear lost segment state or K reuse");
        $display("PASS: all four segments, synchronous ordering, missing segment and K reuse");
        $finish;
    end
endmodule
