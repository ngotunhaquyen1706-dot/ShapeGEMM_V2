`timescale 1ns/1ps
module tb_threshold_and_keep;
    logic clk=0, rst=1, in_valid=0, out_valid;
    always #5 clk=~clk;
    logic signed [23:0] protected_0, protected_1, protected_2;
    logic [14:0] lambda_q14;
    logic signed [23:0] delta_q12;
    logic signed [47:0] threshold_num;
    logic signed [23:0] score;
    logic causal_valid, mandatory_keep, keep;
    threshold_unit tu (.*);
    keep_comparator kc (.*);
    task automatic update_threshold;
        @(negedge clk); in_valid=1;
        @(negedge clk); in_valid=0;
        repeat(2) @(negedge clk);
        if(!out_valid) $fatal(1,"threshold pipeline latency");
    endtask
    initial begin
        repeat(2) @(negedge clk); rst=0;
        protected_0=2; protected_1=1; protected_2=3;
        lambda_q14=8192; delta_q12=2048; update_threshold();
        if (threshold_num !== -48'sd100540416) $fatal(1,"threshold mismatch %0d",threshold_num);
        causal_valid=1; mandatory_keep=0; score=-2048; #1;
        if (keep !== 0) $fatal(1,"below-threshold candidate should drop");
        score=0; #1;
        if (keep !== 1) $fatal(1,"above-threshold candidate should keep");
        causal_valid=0; mandatory_keep=1; #1;
        if (keep !== 0) $fatal(1,"future block must be dropped");
        causal_valid=1; #1;
        if (keep !== 1) $fatal(1,"mandatory block must be kept");
        protected_0=24'sh800000; protected_1=24'sh800000; protected_2=24'sh800000;
        lambda_q14=368; delta_q12=-133; update_threshold();
        if (threshold_num !== -48'sd412310323200)
            $fatal(1,"negative maximum widened incorrectly");
        protected_0=-100; protected_1=-100; protected_2=-100;
        delta_q12=0; mandatory_keep=0; score=-100; update_threshold(); #1;
        if (keep !== 1) $fatal(1,"optional threshold tie should keep");
        $display("PASS: threshold_unit and keep_comparator self-check");
        $finish;
    end
endmodule
