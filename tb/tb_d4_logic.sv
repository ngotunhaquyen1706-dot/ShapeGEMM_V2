`timescale 1ns/1ps
module tb_d4_logic;
    logic [5:0] query_block, key_block;
    logic causal_valid, mandatory_keep, threshold_candidate;
    integer i,j;
    d4_logic dut (.*);
    initial begin
        for (i=0; i<64; i=i+1) begin
            for (j=0; j<64; j=j+1) begin
                query_block=i; key_block=j; #1;
                if (causal_valid !== (j<=i)) $fatal(1,"causal mismatch i=%0d j=%0d",i,j);
                if (mandatory_keep !== ((j<=i) && ((i<3)||(j==0)||(j==i)||(j==i-1))))
                    $fatal(1,"mandatory mismatch i=%0d j=%0d",i,j);
                if (threshold_candidate !== ((j<=i) && !(i<3||j==0||j==i||j==i-1)))
                    $fatal(1,"candidate mismatch i=%0d j=%0d",i,j);
            end
        end
        $display("PASS: d4_logic exhaustive 64x64 classification");
        $finish;
    end
endmodule
