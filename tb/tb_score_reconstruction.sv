`timescale 1ns/1ps
module tb_score_reconstruction;
    logic clk=0, rst=1, in_valid=0, out_valid;
    logic [11:0] in_tag=0, out_tag;
    always #5 clk=~clk;
    logic signed [20:0] dot_value;
    logic [19:0] scale_q, scale_k;
    logic signed [23:0] score_value;
    score_reconstruction dut (.*);

    task automatic check(input integer d, input integer q, input integer k,
                         input integer expected);
        begin
            @(negedge clk);
            in_tag=in_tag+1'b1;
            dot_value=d; scale_q=q; scale_k=k; in_valid=1;
            @(negedge clk); in_valid=0;
            repeat(2) begin
                if(out_valid) $fatal(1,"score output too early");
                @(negedge clk);
            end
            @(negedge clk);
            if(!out_valid || out_tag!==in_tag) $fatal(1,"score latency/tag mismatch");
            if (score_value !== expected)
                $fatal(1,"score mismatch d=%0d q=%0d k=%0d expected=%0d got=%0d",
                       d,q,k,expected,score_value);
        end
    endtask
    initial begin
        repeat(2) @(negedge clk); rst=0;
        check(0, 1, 1, 0);
        check(1, 512, 8192, 0);        // +0.5 ties to even zero
        check(3, 512, 8192, 2);        // +1.5 ties to even two
        check(-3, 512, 8192, -2);       // symmetric negative rounding
        check(1032256, 1048575, 1048575, 8388607); // legal dot maximum, positive saturation
        check(-1032256, 1048575, 1048575, -8388608); // negative saturation
        @(negedge clk);
        in_valid=1; in_tag=12'h100; dot_value=3; scale_q=512; scale_k=8192;
        @(negedge clk);
        in_tag=12'h101; dot_value=-3;
        @(negedge clk); in_valid=0;
        repeat(2) @(negedge clk);
        if (!out_valid || out_tag !== 12'h100 || score_value !== 24'sd2)
            $fatal(1,"first back-to-back score mismatch");
        @(negedge clk);
        if (!out_valid || out_tag !== 12'h101 || score_value !== -24'sd2)
            $fatal(1,"second back-to-back score mismatch");
        @(negedge clk);
        if (out_valid) $fatal(1,"unexpected score after burst");
        $display("PASS: score reconstruction accepts consecutive cycles, II=1");
        $display("PASS: score_reconstruction self-check");
        $finish;
    end
endmodule
