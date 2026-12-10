`timescale 1ns/1ps
module tb_shapegemm_v2 #(
    parameter integer WORKSPACE_TILES = 64
);
    logic clk=0, rst=1;
    always #5 clk=~clk;
    logic cfg_valid=0, cfg_ready, cfg_reuse_kv;
    logic [15:0] cfg_job, cfg_kv_epoch;
    logic [11:0] cfg_context;
    logic [4:0] cfg_layer;
    logic [3:0] cfg_head;
    logic [1:0] cfg_profile;
    logic [7:0] cfg_kv_group;
    logic start=0, abort_job=0, start_ready, busy, done, error;
    logic av_start=0, qk_done, av_start_ready;
    logic [5:0] host_mask_query=0;
    logic host_mask_valid;
    logic [63:0] host_mask;
    logic [3:0] error_code;
    logic [15:0] status_job;
    logic rep_valid=0, rep_key, rep_ready;
    logic [5:0] rep_block;
    logic [1:0] rep_segment;
    logic [127:0] rep_codes;
    logic [19:0] rep_scale;
    logic operand_valid=0, operand_ready;
    logic [1:0] operand_kind;
    logic [255:0] operand_data;
    logic keep_valid, keep_ready=0;
    logic [5:0] query_block;
    logic [63:0] keep_mask;
    logic [6:0] keep_count;
    logic qk_valid, qk_ready=0;
    logic [1023:0] qk_data;
    logic [5:0] key_block, tile_index, chunk_index, query_tokens, key_tokens;
    logic [5:0] batch_index, packed_tile_index;
    logic [4:0] token_row;
    logic qk_chunk_last, qk_query_last, qk_batch_last;
    logic a8_valid=0, a8_ready;
    logic [15:0] a8_job;
    logic [5:0] a8_query, a8_key, a8_tile, a8_chunk, a8_batch;
    logic [4:0] a8_row;
    logic [255:0] a8_data;
    logic av_valid, av_ready=0;
    logic [1023:0] av_data;
    logic [4:0] av_row;
    logic av_half, av_last;
    logic [255:0] q_vectors [0:4095];
    logic [255:0] a_vectors [0:63][0:2047];
    logic [1023:0] av_vectors [0:63][0:63];
    integer keys [0:63][0:63];
    integer counts [0:63];
    integer batches [0:63];
    logic [63:0] masks [0:63];
    integer fd, stalls=0;
    string vector_path;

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

    shapegemm_v2_top #(.WORKSPACE_TILES(WORKSPACE_TILES)) dut (.*);

    task automatic check(input bit ok, input string msg);
        if (!ok) $fatal(1, "job=%0d Q=%0d tile=%0d row=%0d %s",
                        cfg_job, query_block, tile_index, token_row, msg);
    endtask

    task automatic send_operand(input int kind, input logic [255:0] word_data);
        operand_kind=2'(kind);
        operand_data=word_data;
        operand_valid=1;
        do begin
            @(posedge clk);
            if (!operand_ready) stalls++;
        end while (!operand_ready);
        @(negedge clk);
        operand_valid=0;
    endtask

    task automatic expect_error(input int code);
        check(error && !busy && error_code==code, "wrong error status");
    endtask

    task automatic read_query(input int q, tokens, output int batch_last);
        logic [63:0] mask;
        logic [1023:0] expected;
        int n, key, cap, qn, kn, batch, offset, bank;
        bit chunk_last, query_last;
        check($fscanf(fd,"%h %d %d %d %d",mask,n,batch,offset,batch_last)==5, "read KEEP reference");
        bank=q;
        counts[bank]=n;
        masks[q]=mask;
        batches[bank]=batch;
        qn=(tokens-32*q<32)?tokens-32*q:32;
        cap=WORKSPACE_TILES;
        while (!keep_valid) @(negedge clk);
        repeat (3) begin
            check(keep_valid && keep_mask===mask && keep_count==n && query_block==q,
                  "KEEP mask/count during stall");
            @(negedge clk);
        end
        keep_ready=1;
        @(negedge clk);
        keep_ready=0;
        for (int t=0;t<n;t++) begin
            for (int r=0;r<32;r++) begin
                check($fscanf(fd,"%d %h %h",key,expected,a_vectors[bank][32*t+r])==3, "read QK/A8 references");
                keys[bank][t]=key;
                kn=(tokens-32*key<32)?tokens-32*key:32;
                chunk_last=(r==31 && ((t+1)%cap==0 || t+1==n));
                query_last=(r==31 && t+1==n);
                while (!qk_valid) @(negedge clk);
                repeat ((r==0)?3:1) begin
                    check(qk_valid && qk_data===expected &&
                          key_block==key && tile_index==t && token_row==r &&
                          query_block==q && chunk_index==t/cap &&
                          batch_index==batch && packed_tile_index==offset+t%cap &&
                          query_tokens==qn && key_tokens==kn &&
                          qk_chunk_last==chunk_last && qk_query_last==query_last &&
                          qk_batch_last==(query_last && batch_last!=0),
                          $sformatf("QK or metadata mismatch: expected lane0=%h got=%h",expected[31:0],qk_data[31:0]));
                    @(negedge clk);
                end
                qk_ready=1;
                @(negedge clk);
                qk_ready=0;
            end
        end
        for (int i=0;i<2*qn;i++)
            check($fscanf(fd,"%h",av_vectors[bank][i])==1, "read AV reference");
    endtask

    task automatic feed_query(input int q, tokens, mode);
        int bank, n, qn, cap, begin_tile, end_tile;
        bank=q;
        n=counts[bank];
        qn=(tokens-32*q<32)?tokens-32*q:32;
        cap=WORKSPACE_TILES;
        repeat (11) begin
            check(!av_valid, "AV appeared before complete A8");
            @(negedge clk);
        end
        for (begin_tile=0; begin_tile<n; begin_tile+=cap) begin
            end_tile=(begin_tile+cap<n)?begin_tile+cap:n;
            for (int t=begin_tile;t<end_tile;t++) begin
                for (int r=0;r<32;r++) begin
                    a8_job=cfg_job+16'(mode==2);
                    a8_query=6'(q);
                    a8_key=6'(keys[bank][t]);
                    a8_tile=6'(t);
                    a8_chunk=6'(t/cap);
                    a8_row=5'(r);
                    a8_batch=6'(batches[bank]);
                    a8_data=a_vectors[bank][32*t+r];
                    a8_valid=1;
                    do begin
                        @(posedge clk);
                        if (!a8_ready) stalls++;
                    end while (!a8_ready);
                    @(negedge clk);
                    a8_valid=0;
                    if (mode==2) begin
                        expect_error(4);
                        return;
                    end
                end
            end
        end
        if (mode==10) begin
            while (!dut.av_phase) @(negedge clk);
            repeat(4) @(negedge clk);
            cancel_active();
            return;
        end
        for (int r=0;r<qn;r++) begin
            for (int h=0;h<2;h++) begin
                while (!av_valid) @(negedge clk);
                if (mode==7) begin
                    cancel_active();
                    return;
                end
                repeat ((r==0)?4:1) begin
                    check(av_valid && av_data===av_vectors[bank][2*r+h] && av_row==r && av_half==h &&
                          query_block==q && av_last==(r==qn-1 && h==1), "AV or metadata mismatch");
                    @(negedge clk);
                end
                av_ready=1;
                @(negedge clk);
                av_ready=0;
            end
        end
    endtask

    task automatic cancel_active;
        abort_job=1;
        @(negedge clk);
        abort_job=0;
        expect_error(5);
        check(!qk_valid && !av_valid && !a8_ready && !qk_done, "stale output after abort");
    endtask

    task automatic run_job;
        int job, tokens, profile, layer, head, epoch, group, reuse, mode, blocks, initial_words;
        logic [255:0] word_data;
        logic [511:0] vector_codes;
        logic [127:0] saved_key_segment;
        int end_batch;
        check($fscanf(fd,"%d %d %d %d %d %d %d %d %d",
                      job,tokens,profile,layer,head,epoch,group,reuse,mode)==9, "read job descriptor");
        check(cfg_ready, "configuration unavailable");
        cfg_job=16'(job);
        cfg_context=12'(tokens);
        cfg_profile=2'(profile);
        cfg_layer=5'(layer);
        cfg_head=4'(head);
        cfg_kv_epoch=16'(epoch);
        cfg_kv_group=8'(group);
        cfg_reuse_kv=1'(reuse);
        cfg_valid=1;
        @(negedge clk);
        cfg_valid=0;
        if (mode==3) begin
            expect_error(2);
        end else if (mode==8 || mode==9) begin
            saved_key_segment=dut.predictor.reps.key_codes[0];
            rep_valid=1;
            rep_block=0;
            rep_segment=0;
            rep_key=(mode==9);
            rep_codes=(mode==8) ? {16{8'h80}} : {16{8'h16}};
            rep_scale=20'd65536;
            do @(posedge clk); while(!rep_ready);
            @(negedge clk); rep_valid=0;
            expect_error(3);
            if(mode==9)
                check(dut.predictor.reps.key_codes[0]===saved_key_segment &&
                      dut.predictor.reps.key_valid[0], "rejected write modified resident K");
        end else begin
            blocks=(tokens+31)/32;
            initial_words=64*((blocks<4)?blocks:4);
            for (int bank=0;bank<(reuse?1:2);bank++) begin
                for (int r=0;r<blocks;r++) begin
                    check($fscanf(fd,"%h %h",vector_codes,rep_scale)==2, "read representative");
                    rep_key=1'(bank);
                    rep_block=6'(r);
                    for (int seg=0;seg<4-int'(mode==1 && bank==0 && r==0);seg++) begin
                        rep_segment=2'(seg);
                        rep_codes=vector_codes[128*seg +: 128];
                        rep_valid=1;
                        do @(posedge clk); while (!rep_ready);
                        @(negedge clk);
                    end
                end
            end
            rep_valid=0;
            for (int n=0;n<64*blocks;n++)
                check($fscanf(fd,"%h",q_vectors[n])==1, "read Q");
            for (int n=0;n<initial_words;n++) send_operand(0,q_vectors[n]);
            if (!reuse) begin
                for (int kind=1;kind<=2;kind++) begin
                    for (int n=0;n<64*blocks;n++) begin
                        check($fscanf(fd,"%h",word_data)==1, "read K/V");
                        send_operand(kind,word_data);
                    end
                end
            end
            check(start_ready==(mode!=1), "wrong readiness at start");
            start=1;
            av_start=1;
            #1;
            check(!av_start_ready && !a8_ready, "accepted AV ahead of QK");
            @(negedge clk);
            start=0;
            av_start=0;
            if (mode==1) expect_error(3);
            else if (mode==5) begin
                repeat(3) @(negedge clk);
                cancel_active();
            end else if (mode==6 || mode==11) begin
                keep_ready=1;
                if (mode==6) while(!qk_valid) @(negedge clk);
                else begin
                    @(posedge dut.fread);
                    repeat(4) @(negedge clk);
                end
                cancel_active();
                keep_ready=0;
            end else begin
                fork
                    begin
                        for (int n=initial_words;n<64*blocks;n++) send_operand(0,q_vectors[n]);
                    end
                    begin
                        for (int q=0;q<blocks;q++) begin
                            check(!av_start_ready && !a8_ready && !av_valid, "AV active during QK");
                            read_query(q,tokens,end_batch);
                        end
                    end
                join
                check(qk_done && av_start_ready && busy && !done, "missing QK phase boundary");
                a8_valid=1;
                for (int q=0;q<blocks;q++) begin
                    host_mask_query=6'(q);
                    #1;
                    check(host_mask_valid && host_mask===masks[q] && !a8_ready && !av_valid,
                          "host mask read or pending AV handshake");
                    @(negedge clk);
                end
                a8_valid=0;
                if (mode==4) cancel_active();
                else begin
                    av_start=1;
                    @(negedge clk);
                    av_start=0;
                    for (int q=0;q<blocks;q++) begin
                        feed_query(q,tokens,mode);
                        if (mode==2 || mode==7 || mode==10) break;
                    end
                    if (mode==0) check(done && !error && !busy, "missing job completion");
                end
            end
        end
        check(status_job==job, "wrong status job ID");
        $display("SYSTEM JOB PASS job=%0d tokens=%0d profile=%0d reuse=%0d mode=%0d stalls=%0d",
                 job,tokens,profile,reuse,mode,stalls);
    endtask

    initial begin
        int jobs;
        repeat (4) @(negedge clk);
        rst=0;
        load_coefficients();
        #1;
        @(negedge clk);
        check($value$plusargs("VECTORS=%s",vector_path)==1, "missing vectors argument");
        fd=$fopen(vector_path,"r");
        check(fd!=0 && $fscanf(fd,"%d",jobs)==1, "open vectors");
        for (int j=0;j<jobs;j++) run_job();
        $fclose(fd);
        $display("SHAPEGEMM SYSTEM PASS jobs=%0d workspace=%0d stalls=%0d", jobs,WORKSPACE_TILES,stalls);
        $finish;
    end

    initial begin
        repeat (4_000_000) @(posedge clk);
        $fatal(1,"system watchdog");
    end
endmodule
