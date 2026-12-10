`timescale 1ns/1ps
module tb_predictor_top;
    logic clk=0;
    always #5 clk=~clk;
    logic rst, rep_wr_en, rep_wr_is_key, start;
    logic [5:0] rep_wr_addr, mask_rd_query, mask_rd_key;
    logic abort_job=0, rep_wr_error;
    logic [1:0] rep_wr_segment=0;
    logic [127:0] rep_wr_codes;
    logic [19:0] rep_wr_scale;
    logic [6:0] num_groups;
    logic [1:0] profile;
    logic [4:0] layer;
    logic [3:0] head;
    logic busy,done,config_valid,mask_rd_keep,mask_row_ready;
    logic rep_wr_ready;
    logic clear_query_valid=0, clear_key_valid=0, rep_clear_ready;
    logic [5:0] mask_rd_row_query;
    logic [63:0] mask_rd_row;
    logic [6:0] kept_block_count;
    integer idx;
    logic coeff_table_valid = 0, coeff_wr_en = 0;
    logic [9:0] coeff_wr_addr;
    logic [38:0] coeff_wr_data;
    logic [38:0] coeff_fixture [0:1007];

    task automatic load_coefficients;
        $readmemh("ShapeGEMM_V2/sim/coefficients_test.mem", coeff_fixture);
        for (int word_index = 0; word_index < 1008; word_index++) begin
            coeff_wr_en = 1;
            coeff_wr_addr = 10'(word_index);
            coeff_wr_data = coeff_fixture[word_index];
            @(negedge clk);
        end
        coeff_wr_en = 0;
        coeff_table_valid = 1;
    endtask

    predictor_top dut (.*);

    task automatic load_rep(input logic is_key, input logic [5:0] addr, input logic zero_vec);
        begin
            @(negedge clk);
            rep_wr_en=1; rep_wr_is_key=is_key; rep_wr_addr=addr;
            rep_wr_scale=20'd65536;
            for (int seg=0;seg<4;seg++) begin
                rep_wr_segment=2'(seg);
                rep_wr_codes=zero_vec ? '0 : {16{8'd127}};
                @(negedge clk);
            end
            rep_wr_en=0;
            #1;
        end
    endtask
    task automatic check_mask(input logic [5:0] q,input logic [5:0] k,input logic expected);
        begin
            mask_rd_query=q; mask_rd_key=k; #1;
            if(mask_rd_keep !== expected) $fatal(1,"mask mismatch q=%0d k=%0d",q,k);
        end
    endtask
    initial begin
        rst=1; rep_wr_en=0; rep_wr_is_key=0; rep_wr_addr=0; rep_wr_codes='0;
        rep_wr_scale=0; start=0; num_groups=4; profile=0; layer=0; head=0;
        mask_rd_query=0; mask_rd_key=0; mask_rd_row_query=0;
        repeat(2) @(negedge clk); rst=0;
        load_coefficients();
        #1; if(config_valid) $fatal(1,"incomplete representative set accepted");
        for(idx=0;idx<4;idx=idx+1) load_rep(0,idx,0);
        for(idx=0;idx<4;idx=idx+1) load_rep(1,idx,(idx==1));
        if(!config_valid) $fatal(1,"valid coefficient/config rejected");
        @(negedge clk); start=1; rep_wr_en=1; rep_wr_addr=0;
        rep_wr_is_key=1; rep_wr_codes='0; rep_wr_scale=0;
        #1; if (rep_wr_ready) $fatal(1,"start did not take priority over write");
        @(negedge clk); start=0; rep_wr_addr=2;
        #1; if (rep_wr_ready) $fatal(1,"busy write accepted");
        @(negedge clk); rep_wr_en=0;
        if (dut.reps.key_codes[0] !== {16{8'd127}} ||
            dut.reps.key_codes[8] !== {16{8'd127}} ||
            dut.reps.key_scale[0] !== 20'd65536 ||
            dut.reps.key_scale[2] !== 20'd65536)
            $fatal(1,"rejected write modified representative vector or scale");
        $display("PASS: start collision and busy writes rejected; K0/K2 codes and scales intact");
        wait(done); @(negedge clk); #1;
        check_mask(3,0,1); check_mask(3,1,0); check_mask(3,2,1); check_mask(3,3,1);
        check_mask(1,0,1);
        mask_rd_row_query=3; #1;
        if (!mask_row_ready || kept_block_count != 3 || mask_rd_row[3:0] != 4'b1101)
            $fatal(1,"row mask interface/count mismatch");

        // Back-to-back job with no reset must clear the previous job's mask.
        @(negedge clk); num_groups=1; start=1;
        @(negedge clk); start=0;
        wait(done); @(negedge clk); #1;
        mask_rd_row_query=3; #1;
        if (mask_row_ready || mask_rd_row != 0)
            $fatal(1,"stale row survived job clear");
        check_mask(0,0,1);
        $display("PASS: predictor_top end-to-end four-group self-check");
        $finish;
    end
endmodule
