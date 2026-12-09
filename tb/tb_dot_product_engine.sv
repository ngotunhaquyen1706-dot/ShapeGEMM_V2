`timescale 1ns/1ps
module tb_dot_product_engine;
    logic clk=0, rst=1, start=0;
    always #5 clk=~clk;
    logic [127:0] query_codes, key_codes;
    logic rd_en, rd_valid=0, result_ready=0;
    logic [1:0] rd_segment;
    logic busy, start_ready, done, invalid_codes;
    logic signed [20:0] dot_result;
    integer qbase, kval;
    dot_product_engine dut (.*);

    always_ff @(posedge clk) begin
        rd_valid<=rd_en;
        if(rd_en) begin
            query_codes<={16{8'(qbase+int'(rd_segment))}};
            key_codes<={16{8'(kval)}};
        end
    end
    task automatic run_case(input int qval, k, expected, input bit invalid);
        qbase=qval; kval=k; start=1;
        @(negedge clk); start=0;
        while(!done) @(negedge clk);
        repeat(4) begin
            if (!done || busy || start_ready || dot_result!==21'(expected) || invalid_codes!==invalid)
                $fatal(1,"dot result expected %0d got %0d",expected,dot_result);
            @(negedge clk);
        end
        result_ready=1;
        @(negedge clk); result_ready=0;
    endtask

    initial begin
        repeat(2) @(negedge clk); rst=0;
        run_case(1,1,160,0);
        run_case(-127,127,16*(-127-126-125-124)*127,0);
        run_case(124,127,16*(124+125+126+127)*127,0);
        run_case(-128,-128,0,1);
        // Accept a successor on the completion edge, then stall past its
        // completion. The first result must survive intact until retirement.
        qbase=1; kval=1; start=1;
        @(negedge clk); start=0;
        while(!start_ready) @(negedge clk);
        qbase=2; start=1;
        @(negedge clk); start=0;
        repeat(10) begin
            if (!done || start_ready || dot_result !== 21'sd160)
                $fatal(1,"overlapping dot overwrote a stalled result");
            @(negedge clk);
        end
        result_ready=1;
        @(negedge clk); result_ready=0;
        if (!done || busy || dot_result !== 21'sd224 || invalid_codes)
            $fatal(1,"successor missing after releasing stalled result");
        result_ready=1;
        @(negedge clk);
        $display("PASS: streamed dot, signed boundaries, rejected -128 and output hold");
        $finish;
    end
    initial begin #10000; $fatal(1,"dot timeout"); end
endmodule
