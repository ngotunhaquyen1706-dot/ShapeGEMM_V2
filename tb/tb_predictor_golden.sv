`timescale 1ns/1ps
module tb_predictor_golden;
    logic clk=0;
    always #5 clk=~clk;
    logic rst=1, rep_wr_en=0, rep_wr_is_key=0, start=0;
    logic [5:0] rep_wr_addr=0, mask_rd_query=0, mask_rd_key=0, mask_rd_row_query=0;
    logic abort_job=0, rep_wr_error;
    logic [1:0] rep_wr_segment=0;
    logic [127:0] rep_wr_codes=0;
    logic [19:0] rep_wr_scale=0;
    logic [6:0] num_groups=0, kept_block_count;
    logic [1:0] profile=0;
    logic [4:0] layer=0;
    logic [3:0] head=0;
    logic busy, done, config_valid, mask_rd_keep, mask_row_ready, rep_wr_ready;
    logic [63:0] mask_rd_row;
    logic clear_query_valid=0, clear_key_valid=0, rep_clear_ready;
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

    logic [511:0] vector_codes;
    logic [19:0] q_scales [0:63], k_scales [0:63];
    int fd, jobs, tokens, count, reuse_key, key, dot, score, expected_count;
    int q;
    longint threshold;
    logic [63:0] expected_row;
    int cycles=0, start_cycle, expected_requests;
    int actual_requests=0, actual_scores=0, actual_dots=0, actual_thresholds=0;
    int request_cycle [0:4095], score_cycle [0:4095];
    logic [11:0] request_tag [0:4095], result_tag [0:4095];
    logic signed [20:0] result_dot [0:4095];
    logic signed [23:0] result_score [0:4095];
    logic [19:0] result_q_scale [0:4095], result_k_scale [0:4095];
    logic signed [47:0] result_threshold [0:511];
    int request_index, dot_index, score_index, threshold_index, q_start_request;
    int min_request_ii, min_score_ii, max_inflight;

    always @(posedge clk) begin
        cycles <= cycles+1;
        if (dut.dot_accept) begin
            request_cycle[actual_requests] <= cycles;
            request_tag[actual_requests] <= {dut.dot_query,dut.dot_key};
            actual_requests <= actual_requests+1;
        end
        if (dut.dot_done) begin
            if (dut.dot_tag !== request_tag[actual_dots]) $fatal(1,"dot result order");
            result_dot[actual_dots] <= dut.dot_value;
            result_q_scale[actual_dots] <= dut.q_scale_hold;
            result_k_scale[actual_dots] <= dut.k_scale_hold;
            actual_dots <= actual_dots+1;
        end
        if (dut.score_valid) begin
            result_tag[actual_scores] <= dut.score_tag;
            result_score[actual_scores] <= dut.score_value;
            score_cycle[actual_scores] <= cycles;
            actual_scores <= actual_scores+1;
        end
        if (dut.controller.threshold_valid) begin
            result_threshold[actual_thresholds] <= dut.controller.threshold;
            actual_thresholds <= actual_thresholds+1;
        end
    end
    initial begin
        #2000000;
        $fatal(1,"golden regression timeout");
    end

    initial begin
        fd=$fopen("ShapeGEMM_V2/sim/predictor_vectors.dat","r");
        if (!fd || $fscanf(fd,"%d",jobs)!=1) $fatal(1,"missing golden vectors");
        repeat(2) @(negedge clk);
        rst=0;
        load_coefficients();
        for (int job=0; job<jobs; job++) begin
            if ($fscanf(fd,"%d %d %d %d %d",tokens,profile,layer,head,reuse_key)!=5)
                $fatal(1,"missing job header");
            count=(tokens+31)/32;
            num_groups=count;
            clear_query_valid=1; clear_key_valid=(reuse_key==0);
            #1;
            if (rep_clear_ready !== 1'b1 || config_valid !== 1'b0)
                $fatal(1,"clear was not accepted");
            @(negedge clk);
            clear_query_valid=0; clear_key_valid=0;
            for (int r=0; r<(reuse_key ? count : 2*count); r++) begin
                rep_wr_en=1; rep_wr_is_key=(r>=count); rep_wr_addr=r%count;
                if ($fscanf(fd,"%h %h",vector_codes,rep_wr_scale)!=2)
                    $fatal(1,"missing representative");
                if (rep_wr_is_key) k_scales[rep_wr_addr]=rep_wr_scale;
                else q_scales[rep_wr_addr]=rep_wr_scale;
                for (int seg=0;seg<4;seg++) begin
                    rep_wr_segment=2'(seg);
                    rep_wr_codes=vector_codes[128*seg +: 128];
                    @(negedge clk);
                end
            end
            rep_wr_en=0;
            #1; if (!config_valid) $fatal(1,"configuration refused");
            start_cycle=cycles;
            expected_requests=actual_requests;
            request_index=actual_requests;
            dot_index=actual_dots;
            score_index=actual_scores;
            threshold_index=actual_thresholds;
            min_request_ii=10000;
            min_score_ii=10000;
            max_inflight=0;
            start=1;
            @(negedge clk); start=0;
            // Change every live configuration input while the job is running.
            num_groups=0; profile=3; layer=31; head=15;
            @(posedge clk);
            for (q=0; q<count; q++) begin
                if ($fscanf(fd,"%h %d",expected_row,expected_count)!=2)
                    $fatal(1,"missing expected row");
                mask_rd_row_query=q;
                wait(dut.mask_row_done && dut.completed_query==q);
                @(posedge clk); #1;
                if (q>=3) begin
                    q_start_request=request_index;
                    expected_requests+=q+1;
                    if ($fscanf(fd,"%d",threshold)!=1) $fatal(1,"missing threshold");
                    if (actual_thresholds != threshold_index+1 ||
                        result_threshold[threshold_index] !== 48'(threshold))
                        $fatal(1,"wrong threshold job=%0d q=%0d actual=%0d expected=%0d",
                               job,q,result_threshold[threshold_index],threshold);
                    threshold_index++;
                    for (int n=0; n<=q; n++) begin
                        if ($fscanf(fd,"%d %d %d",key,dot,score)!=3)
                            $fatal(1,"missing expected dot/score");
                        if (request_tag[request_index] !== {6'(q),6'(key)} ||
                            result_tag[score_index] !== {6'(q),6'(key)} ||
                            result_q_scale[dot_index] !== q_scales[q] ||
                            result_k_scale[dot_index] !== k_scales[key] ||
                            result_dot[dot_index] !== 21'(dot) ||
                            result_score[score_index] !== 24'(score))
                            $fatal(1,"transaction mismatch q=%0d k=%0d dot=%0d/%0d score=%0d/%0d",
                                   q,key,result_dot[dot_index],dot,result_score[score_index],score);
                        if (n>0) begin
                            if (request_cycle[request_index]-request_cycle[request_index-1] < min_request_ii)
                                min_request_ii=request_cycle[request_index]-request_cycle[request_index-1];
                            if (score_cycle[score_index]-score_cycle[score_index-1] < min_score_ii)
                                min_score_ii=score_cycle[score_index]-score_cycle[score_index-1];
                        end
                        for (int previous=q_start_request; previous<=request_index; previous++)
                            if (score_cycle[score_index-(request_index-previous)] >= request_cycle[request_index] &&
                                request_index-previous+1 > max_inflight)
                                max_inflight=request_index-previous+1;
                        request_index++;
                        dot_index++;
                        score_index++;
                    end
                    if (actual_requests != request_index || actual_dots != dot_index || actual_scores != score_index)
                        $fatal(1,"row published with unexpected transaction counts q=%0d",q);
                end
                if (!mask_row_ready || mask_rd_row !== expected_row ||
                    kept_block_count !== 7'(expected_count))
                    $fatal(1,"published mask mismatch job=%0d q=%0d",job,q);
            end
            wait(done);
            @(negedge clk);
            if (count<64) begin
                mask_rd_row_query=63; mask_rd_query=63; mask_rd_key=63;
                #1;
                if ({mask_row_ready,mask_rd_row,mask_rd_keep,kept_block_count} !== '0)
                    $fatal(1,"stale row exposed");
            end
            if (actual_requests != expected_requests) $fatal(1,"extra or missing dot requests");
            $display("PASS: job=%0d tokens=%0d groups=%0d cycles=%0d",
                     job,tokens,count,cycles-start_cycle-1);
            if (count>=8) begin
                if (min_request_ii != 5 || min_score_ii != 5 || max_inflight < 2)
                    $fatal(1,"overlap coverage or initiation interval mismatch");
                $display("OVERLAP tokens=%0d dot_ii=%0d score_stream_ii=%0d in_flight=%0d",
                         tokens,min_request_ii,min_score_ii,max_inflight);
            end
            if (reuse_key) $display("PASS TC10: K reuse is bit-exact with Python Golden Model");
            @(negedge clk);
        end
        // Abort with the first score in reconstruction while the next dot runs.
        num_groups=count;
        profile=1; layer=2; head=3;
        start=1;
        @(negedge clk); start=0;
        wait(dut.dot_done && dut.dot_busy);
        @(posedge clk);
        @(negedge clk);
        abort_job=1;
        @(negedge clk); abort_job=0;
        repeat(12) begin
            @(negedge clk);
            if (busy || done || dut.score_valid || dut.dot_done || dut.mask_wr_en || mask_row_ready)
                $fatal(1,"stale pipeline output after abort");
        end
        num_groups=1;
        #1; if (!config_valid) $fatal(1,"representatives lost after abort");
        start=1;
        @(negedge clk); start=0;
        wait(done);
        @(negedge clk);
        mask_rd_row_query=0;
        #1; if (!mask_row_ready || mask_rd_row !== 64'd1) $fatal(1,"recovery mask mismatch");
        $display("PASS: abort with overlapping dot/score and restart without reset");
        $fclose(fd);
        $display("PASS TC13: predictor golden stage-by-stage integration across %0d jobs",jobs);
        $finish;
    end
endmodule

