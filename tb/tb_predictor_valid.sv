`timescale 1ns/1ps
module tb_predictor_valid;
    logic clk=0;
    always #5 clk=~clk;
    logic rst=1, start=0, rep_wr_en=0, rep_wr_is_key=0;
    logic [5:0] rep_wr_addr=0, mask_rd_query=0, mask_rd_key=0, mask_rd_row_query=0;
    logic abort_job=0, rep_wr_error;
    logic [1:0] rep_wr_segment=0;
    logic [127:0] rep_wr_codes=0;
    logic [19:0] rep_wr_scale=0;
    logic [6:0] num_groups=64, kept_block_count;
    logic [1:0] profile=0;
    logic [4:0] layer=0;
    logic [3:0] head=0;
    logic busy, done, config_valid, rep_wr_ready, mask_rd_keep, mask_row_ready;
    logic [63:0] mask_rd_row;
    logic clear_query_valid=0, clear_key_valid=0, rep_clear_ready;
    localparam logic [511:0] CODES = {64{8'd7}};
    localparam logic [19:0] SCALE = 20'd65536;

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

    task automatic check_maps(input logic [63:0] q_map, k_map);
        if (dut.reps.query_valid !== q_map || dut.reps.key_valid !== k_map)
            $fatal(1,"valid maps Q=%h K=%h expected Q=%h K=%h",
                   dut.reps.query_valid,dut.reps.key_valid,q_map,k_map);
    endtask

    task automatic load(input int first, limit, input logic q, k,
                        input logic [511:0] codes);
        for (int bank=0; bank<2; bank++) begin
            if ((bank==0 && q) || (bank==1 && k)) begin
                for (int addr=first; addr<limit; addr++) begin
                    rep_wr_en=1; rep_wr_is_key=1'(bank); rep_wr_addr=6'(addr);
                    rep_wr_scale=SCALE;
                    for (int seg=0;seg<4;seg++) begin
                        rep_wr_segment=2'(seg);
                        rep_wr_codes=codes[128*seg +: 128];
                        #1;
                        if ({rep_wr_ready,dut.rep_wr_accept} !== 2'b11)
                            $fatal(1,"write refused bank=%0d addr=%0d",bank,addr);
                        @(negedge clk);
                    end
                end
            end
        end
        rep_wr_en=0;
    endtask

    task automatic try_start(input logic accepted);
        start=1;
        #1;
        if (config_valid !== accepted || dut.job_accept !== accepted ||
            rep_wr_ready !== !accepted)
            $fatal(1,"start expected=%b config=%b accept=%b write_ready=%b",
                   accepted,config_valid,dut.job_accept,rep_wr_ready);
        @(negedge clk); start=0;
        if (busy !== accepted || done !== 1'b0)
            $fatal(1,"unexpected busy/done after start");
    endtask

    task automatic complete_job;
        wait(done);
        @(negedge clk);
        if (busy !== 1'b0) $fatal(1,"done without idle");
        mask_rd_query=0; mask_rd_key=0; mask_rd_row_query=0;
        #1;
        if ({mask_row_ready,mask_rd_keep} !== 2'b11 ||
            mask_rd_row !== 64'd1 || kept_block_count !== 7'd1)
            $fatal(1,"incorrect Q0 KEEP mask");
        @(negedge clk);
        if (done !== 1'b0) $fatal(1,"done did not pulse");
    endtask

    task automatic clear_maps(input logic q, k);
        clear_query_valid=q; clear_key_valid=k;
        #1;
`ifndef BASELINE_STALE_VALID
        if ({rep_clear_ready,config_valid,dut.job_accept,
             rep_wr_ready,dut.rep_wr_accept} !== 5'b10000)
            $fatal(1,"clear handshake or priority mismatch");
`endif
        @(negedge clk);
        clear_query_valid=0; clear_key_valid=0;
    endtask

    initial begin
        #1000000;
        $fatal(1,"representative validity timeout");
    end

    initial begin
        repeat(2) @(negedge clk);
        check_maps('0,'0);
        rst=0;
        load_coefficients();
        try_start(0);
        $display("PASS TC01: reset maps");
        load(0,64,1,1,CODES);
        check_maps('1,'1);
        try_start(1);
        complete_job();
        check_maps('1,'1);
        $display("PASS TC02: complete 64-block job");

        layer=1;
        clear_maps(1,1);
        load(0,10,1,1,~CODES);
`ifdef BASELINE_STALE_VALID
        start=1;
        #1;
        $display("TC03 baseline: Q=%h K=%h config_valid=%b job_accept=%b",
                 dut.reps.query_valid,dut.reps.key_valid,config_valid,dut.job_accept);
        @(negedge clk);
        if (busy !== 1'b1) $fatal(1,"baseline bug did not reproduce");
        $fatal(1,"TC03 reproduced: incomplete 10/64 reload started using stale entries");
`else
        check_maps(64'h3ff,64'h3ff);
        try_start(0);
        $display("PASS TC03: 10/64 reload refused after clear");
        load(10,64,1,1,~CODES);
        try_start(1);
        $display("PASS TC04: remaining 54 blocks enable start");

        clear_query_valid=1; clear_key_valid=1; start=1;
        rep_wr_en=1; rep_wr_addr=63; rep_wr_codes='0; rep_wr_scale=0;
        #1;
        if ({rep_clear_ready,rep_wr_ready,config_valid,
             dut.job_accept,dut.rep_wr_accept} !== 5'b00000)
            $fatal(1,"busy request accepted");
        @(negedge clk);
        check_maps('1,'1);
        if (dut.reps.key_codes[252] !== ~CODES[127:0] || dut.reps.key_scale[63] !== SCALE ||
            dut.reps.query_codes[252] !== ~CODES[127:0] || dut.reps.query_scale[63] !== SCALE)
            $fatal(1,"busy request modified payload");
        clear_query_valid=0; clear_key_valid=0; start=0; rep_wr_en=0;
        complete_job();
        $display("PASS TC07: clear/start/write refused while busy");

        head=1; start=1;
        clear_maps(1,0);
        start=0;
        if (busy !== 1'b0) $fatal(1,"start won over clear");
        $display("PASS TC08: clear wins over valid start");
        check_maps('0,'1);
        if (dut.reps.key_codes[252] !== ~CODES[127:0] || dut.reps.key_scale[63] !== SCALE ||
            dut.reps.query_codes[252] !== ~CODES[127:0] || dut.reps.query_scale[63] !== SCALE)
            $fatal(1,"Q clear modified RAM payload");
        try_start(0);
        $display("PASS TC05: Q-only clear preserves K");

        num_groups=4;
        load(0,4,1,0,CODES);
        try_start(1);
        complete_job();
        check_maps(64'hf,'1);
        $display("PASS TC10: same-KV-group head starts with only Q reload (Golden also checks reuse)");

        rep_wr_en=1; rep_wr_is_key=0; rep_wr_addr=0; rep_wr_codes='0;
        clear_maps(0,1);
        rep_wr_en=0;
        check_maps(64'hf,'0);
        if (dut.reps.query_codes[0] !== CODES[127:0] || dut.reps.query_scale[0] !== SCALE ||
            dut.reps.key_codes[252] !== ~CODES[127:0] || dut.reps.key_scale[63] !== SCALE)
            $fatal(1,"K clear or colliding write modified RAM");
        try_start(0);
        $display("PASS TC06: K-only clear preserves Q");
        $display("PASS TC09: clear wins over write to opposite bank");

        head=4; // CPU selects a head in a different KV group.
        clear_maps(1,1);
        check_maps('0,'0);
        load(0,4,1,1,CODES);
        try_start(1);
        complete_job();
        $display("PASS TC11: layer/KV-group change invalidates both banks");

        num_groups=64;
        clear_maps(1,1);
        load(0,4,1,1,CODES);
        check_maps(64'hf,64'hf);
        try_start(0);
        load(4,64,1,1,CODES);
        try_start(1);
        complete_job();
        $display("PASS TC12: 64 -> 4 -> 64 blocks require a full reload");

        try_start(1);
        rst=1; clear_query_valid=1; clear_key_valid=1; start=1; rep_wr_en=1;
        #1;
        if ({rep_clear_ready,rep_wr_ready,config_valid,dut.job_accept,dut.rep_wr_accept} !== '0)
            $fatal(1,"request accepted during reset");
        @(negedge clk);
        check_maps('0,'0);
        if ({busy,done,mask_row_ready} !== '0) $fatal(1,"reset did not abort job");
        rst=0; clear_query_valid=0; clear_key_valid=0; start=0; rep_wr_en=0;
        try_start(0);
        $display("PASS TC14: reset while busy aborts job and clears valid maps");
        $finish;
`endif
    end
endmodule
