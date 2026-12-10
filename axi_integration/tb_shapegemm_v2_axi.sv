`timescale 1ns/1ps
module tb_shapegemm_v2_axi;
    parameter integer WORKSPACE_TILES = 64;
    logic aclk = 0, aresetn = 0;
    always #5 aclk = ~aclk;
    logic [7:0] s_axi_awaddr, s_axi_araddr;
    logic [2:0] s_axi_awprot = 0, s_axi_arprot = 0;
    logic s_axi_awvalid = 0, s_axi_wvalid = 0, s_axi_bready = 0;
    logic s_axi_awready, s_axi_wready, s_axi_bvalid;
    logic [31:0] s_axi_wdata;
    logic [3:0] s_axi_wstrb;
    logic [1:0] s_axi_bresp;
    logic s_axi_arvalid = 0, s_axi_rready = 0, s_axi_arready, s_axi_rvalid;
    logic [31:0] s_axi_rdata;
    logic [1:0] s_axi_rresp;
    logic [63:0] s_axis_tdata, m_axis_tdata;
    logic [7:0] s_axis_tkeep = '1, m_axis_tkeep;
    logic s_axis_tvalid = 0, s_axis_tlast = 0, s_axis_tready;
    logic m_axis_tvalid, m_axis_tlast, m_axis_tready = 0, irq;
    logic [255:0] query_words [0:4095], a8_words [0:63][0:2047];
    logic [1023:0] av_words [0:63][0:63];
    int keys [0:63][0:63], counts [0:63], batches [0:63];
    int fd, job;
    string vector_path;

    shapegemm_v2_axi_top #(.WORKSPACE_TILES(WORKSPACE_TILES)) dut (.*);

    task automatic check(input bit ok, input string message);
        if (!ok) $fatal(1, "job=%0d %s", job, message);
    endtask

    task automatic wr(input logic [7:0] addr, input logic [31:0] data,
                      input logic [3:0] strobe = '1, input logic [1:0] response = 0);
        bit data_first;
        data_first = 1'($urandom);
        fork
            begin
                repeat (data_first ? 3 : 0) @(negedge aclk);
                s_axi_awaddr = addr;
                s_axi_awvalid = 1;
                do @(posedge aclk); while (!s_axi_awready);
                @(negedge aclk);
                s_axi_awvalid = 0;
            end
            begin
                repeat (data_first ? 0 : 3) @(negedge aclk);
                s_axi_wdata = data;
                s_axi_wstrb = strobe;
                s_axi_wvalid = 1;
                do @(posedge aclk); while (!s_axi_wready);
                @(negedge aclk);
                s_axi_wvalid = 0;
            end
        join
        while (!s_axi_bvalid) @(negedge aclk);
        repeat (3) begin
            check(s_axi_bvalid && s_axi_bresp == response, $sformatf("AXI-Lite B addr=%h data=%h expected=%b got=%b valid=%b", addr,data,response,s_axi_bresp,s_axi_bvalid));
            @(negedge aclk);
        end
        s_axi_bready = 1;
        @(negedge aclk);
        s_axi_bready = 0;
    endtask

    task automatic rd(input logic [7:0] addr, output logic [31:0] value,
                      input logic [1:0] response = 0);
        s_axi_araddr = addr;
        s_axi_arvalid = 1;
        do @(posedge aclk); while (!s_axi_arready);
        @(negedge aclk);
        s_axi_arvalid = 0;
        while (!s_axi_rvalid) @(negedge aclk);
        value = s_axi_rdata;
        repeat (2) begin
            check(s_axi_rvalid && s_axi_rdata === value && s_axi_rresp == response, "AXI-Lite R stall/response");
            @(negedge aclk);
        end
        s_axi_rready = 1;
        @(negedge aclk);
        s_axi_rready = 0;
    endtask

    task automatic send_beat(input logic [63:0] data, input bit last,
                             input logic [7:0] keep = '1);
        if ($urandom_range(0,3) == 0) @(negedge aclk);
        s_axis_tvalid = 1;
        s_axis_tdata = data;
        s_axis_tlast = last;
        s_axis_tkeep = keep;
        do @(posedge aclk); while (!s_axis_tready);
        @(negedge aclk);
        s_axis_tvalid = 0;
    endtask

    logic [38:0] coeff_fixture [0:1007];

    task automatic coeff_status(input int count, input logic [2:0] flags);
        logic [31:0] status;
        rd(8'h20,status);
        check(status == ((32'(count) << 8) | 32'(flags)), "coefficient status");
    endtask

    task automatic send_table(input bit final_last = 1, input bit changed = 0);
        for (int i=0; i<1008; i++)
            send_beat({25'b0,coeff_fixture[i]} ^ ((changed && i==336) ? 64'd1 : 64'd0),
                      final_last && i==1007);
    endtask

    task automatic test_coeff_loader;
        $readmemh("coefficients_test.mem",coeff_fixture);
        coeff_status(0,0);
        wr(0,1,'1,2'b10);
        wr(0,2,'1,2'b10);
        wr(8'h20,0,'1,2'b10);
        $display("COEFF PASS inference blocked before load");

        // Keep a valid beat stalled until BEGIN opens the upload path.
        s_axis_tvalid=1; s_axis_tdata={25'b0,coeff_fixture[0]};
        s_axis_tlast=0; s_axis_tkeep='1;
        repeat (4) begin
            @(posedge aclk); check(!s_axis_tready,"unexpected idle ready");
        end
        @(negedge aclk);
        fork
            wr(8'h1c,1);
            begin
                do @(posedge aclk); while (!s_axis_tready);
                @(negedge aclk); s_axis_tvalid=0;
            end
        join
        coeff_status(1,1);
        wr(0,1,'1,2'b10);
        wr(8'h1c,1,'1,2'b10);
        wr(8'h1c,2,'1,2'b10);
        coeff_status(1,4);
        $display("COEFF PASS backpressure and short upload without TLAST");

        wr(8'h1c,1);
        send_beat(0,1);
        coeff_status(0,5);
        wr(8'h1c,2,'1,2'b10);
        coeff_status(0,4);
        wr(8'h1c,1);
        send_beat(0,0,8'h7f);
        coeff_status(0,5);
        wr(8'h1c,4);
        coeff_status(0,4);
        wr(8'h1c,1);
        send_beat(64'h8000_0000_0000_0000,0);
        coeff_status(0,5);
        wr(8'h1c,4);
        wr(8'h1c,1);
        send_table(0);
        coeff_status(1007,5);
        wr(8'h1c,2,'1,2'b10);
        $display("COEFF PASS early/missing TLAST, bad TKEEP and reserved TDATA");

        wr(8'h1c,1);
        send_table();
        send_beat(0,0);
        coeff_status(1008,5);
        wr(8'h1c,2,'1,2'b10);
        coeff_status(1008,4);
        $display("COEFF PASS excess beat after final TLAST");

        wr(8'h1c,1);
        send_beat(0,0);
        wr(8'h1c,4);
        coeff_status(1,4);
        wr(8'h1c,1);
        send_beat(0,0);
        wr(0,16);
        coeff_status(1,4);
        wr(8'h1c,1);
        send_beat(0,0);
        @(negedge aclk); aresetn=0;
        repeat (4) @(negedge aclk);
        aresetn=1;
        coeff_status(0,0);
        $display("COEFF PASS abort, soft reset and hardware reset during upload");

        wr(8'h1c,1);
        send_table(1,1);
        coeff_status(1008,1);
        wr(8'h1c,2);
        coeff_status(1008,2);
        check(dut.core.predictor.coefficients.ram[336] === (coeff_fixture[336] ^ 39'd1),
              "first committed table data");

        wr(8'h1c,1);
        coeff_status(0,1);
        send_table();
        wr(8'h1c,2);
        coeff_status(1008,2);
        for (int i=0; i<1008; i++)
            check(dut.core.predictor.coefficients.ram[i] === coeff_fixture[i],
                  $sformatf("committed RAM word %0d",i));
        wr(0,16);
        coeff_status(1008,2);
        $display("COEFF PASS full upload, replacement, all words and soft reset persistence");
    endtask

    task automatic send_record(input logic [63:0] header, input logic [255:0] payload,
                               input int words, input bit packet_end = 1);
        send_beat(header, 0);
        for (int i=0; i<words; i++) send_beat(payload[64*i +: 64], packet_end && i==words-1);
        // The final beat enters a one-record queue before the core consumes it.
        @(negedge aclk);
    endtask

    task automatic receive(input logic [63:0] expected, input bit last);
        m_axis_tready = $urandom_range(0, 3) != 0;
        do begin
            @(posedge aclk);
            if (m_axis_tvalid)
                check(m_axis_tdata === expected && m_axis_tkeep == '1 && m_axis_tlast == last,
                      $sformatf("AXIS expected %h last=%b got %h last=%b", expected, last, m_axis_tdata, m_axis_tlast));
            if (!(m_axis_tvalid && m_axis_tready)) begin
                @(negedge aclk);
                m_axis_tready = $urandom_range(0, 3) != 0;
            end else break;
        end while (1);
        @(negedge aclk);
        m_axis_tready = 0;
    endtask

    property stable_output;
        @(posedge aclk) disable iff (!aresetn)
            m_axis_tvalid && !m_axis_tready |=>
                m_axis_tvalid && $stable({m_axis_tdata,m_axis_tlast,m_axis_tkeep});
    endproperty
    assert property (stable_output) else $fatal(1, "AXIS payload changed during stall");

    task automatic read_query(input int q, blocks, tokens);
        logic [63:0] mask;
        logic [1023:0] expected;
        int n, batch, offset, batch_end, key, qn;
        bit chunk_last, query_last;
        check($fscanf(fd,"%h %d %d %d %d",mask,n,batch,offset,batch_end)==5, "read KEEP");
        counts[q]=n;
        batches[q]=batch;
        receive({33'b0,7'(n),6'(q),16'(job),2'd0},0);
        receive(mask,0);
        for (int t=0;t<n;t++) begin
            for (int r=0;r<32;r++) begin
                check($fscanf(fd,"%d %h %h",key,expected,a8_words[q][32*t+r])==3, "read QK/A8");
                keys[q][t]=key;
                chunk_last=r==31 && ((t+1)%WORKSPACE_TILES==0 || t+1==n);
                query_last=r==31 && t+1==n;
                receive({2'b0,(query_last && batch_end!=0),query_last,chunk_last,5'(r),
                    6'(offset+t%WORKSPACE_TILES),6'(batch),6'(t/WORKSPACE_TILES),6'(t),
                    6'(key),6'(q),16'(job),2'd1},0);
                for (int i=0;i<16;i++) receive(expected[64*i +:64], i==15 && query_last && q==blocks-1);
            end
        end
        qn=(tokens-32*q<32)?tokens-32*q:32;
        for (int i=0;i<2*qn;i++)
            check($fscanf(fd,"%h",av_words[q][i])==1,"read AV");
    endtask

    task automatic expect_error(input int code);
        logic [31:0] status;
        for (int attempt=0; attempt<4; attempt++) begin
            rd(4,status);
            if (status[2]) break;
        end
        check(status[2] && status[11:8]==code && irq,
              $sformatf("error %0d expected, status %h",code,status));
    endtask

    task automatic drain_aborted_record;
        m_axis_tready=1;
        while (m_axis_tvalid) @(negedge aclk);
        m_axis_tready=0;
    endtask

    task automatic run_job;
        int tokens, profile, layer, head, epoch, group, reuse, mode, blocks, initial_words;
        logic [31:0] status;
        logic [19:0] scale;
        logic [255:0] word_data;
        logic [511:0] codes;
        check($fscanf(fd,"%d %d %d %d %d %d %d %d %d",
                      job,tokens,profile,layer,head,epoch,group,reuse,mode)==9,"job descriptor");
        wr(0,32);
        wr(8,{4'(group),12'(tokens),16'(job)});
        wr(12,{1'(reuse),4'(group>>4),2'(profile),4'(head),5'(layer),16'(epoch)});
        wr(0,1);
        if (mode==3) expect_error(2);
        else if (mode==8 || mode==9) begin
            send_record({32'b0,20'd65536,8'b0,1'(mode==9),3'd0},
                        {128'b0,(mode==8 ? {16{8'h80}} : {16{8'h16}})},2);
            expect_error(3);
        end else begin
            blocks=(tokens+31)/32;
            initial_words=64*((blocks<4)?blocks:4);
            for (int bank=0;bank<(reuse?1:2);bank++) begin
                for (int q=0;q<blocks;q++) begin
                    check($fscanf(fd,"%h %h",codes,scale)==2,"read representative");
                    for (int seg=0;seg<4-int'(mode==1 && bank==0 && q==0);seg++)
                        send_record({32'b0,scale,2'(seg),6'(q),1'(bank),3'd0},
                                    {128'b0,codes[128*seg +: 128]},2,seg==3);
                end
            end
            for (int n=0;n<64*blocks;n++)
                check($fscanf(fd,"%h",query_words[n])==1,"read Q");
            for (int n=0;n<initial_words;n++) send_record(64'd1,query_words[n],4,n==initial_words-1);
            if (!reuse) begin
                for (int kind=2;kind<=3;kind++) begin
                    for (int n=0;n<64*blocks;n++) begin
                        check($fscanf(fd,"%h",word_data)==1,"read K/V");
                        send_record(64'(kind),word_data,4,n==64*blocks-1);
                    end
                end
            end
            rd(4,status);
            check(status[3]==(mode!=1) && !status[4],"readiness at START");
            wr(0,4,'1,2'b10);
            wr(0,2);
            if (mode==1) expect_error(3);
            else if (mode==5) begin
                wr(0,8);
                expect_error(5);
                drain_aborted_record();
            end else if (mode==6 || mode==11) begin
                // Consume KEEP, then abort while the first QK header is stalled.
                begin
                    // The recovery fixture ends after operands for these jobs.
                    while (!m_axis_tvalid) @(negedge aclk);
                    check(m_axis_tdata[23:0]=={6'b0,16'(job),2'd0},"abort KEEP header");
                    receive(m_axis_tdata,0);
                    while (!m_axis_tvalid) @(negedge aclk);
                    receive(m_axis_tdata,0);
                end
                while (!m_axis_tvalid) @(negedge aclk);
                wr(0,8);
                expect_error(5);
                drain_aborted_record();
            end else begin
                fork
                    for (int n=initial_words;n<64*blocks;n++)
                        send_record(64'd1,query_words[n],4,n==64*blocks-1);
                    for (int q=0;q<blocks;q++) read_query(q,blocks,tokens);
                join
                rd(4,status);
                check(status[4] && status[0] && !status[1],"QK phase boundary");
                if (mode==4) begin
                    wr(0,8);
                expect_error(5);
                drain_aborted_record();
            end else begin
                    wr(0,4);
                    for (int q=0;q<blocks;q++) begin
                        int qn;
                        qn=(tokens-32*q<32)?tokens-32*q:32;
                        for (int t=0;t<counts[q];t++) begin
                            for (int r=0;r<32;r++) begin
                                send_record({10'b0,5'(r),6'(batches[q]),6'(t/WORKSPACE_TILES),
                                    6'(t),6'(keys[q][t]),6'(q),16'(job+int'(mode==2)),3'd4},
                                    a8_words[q][32*t+r],4,r==31 && t==counts[q]-1);
                                if (mode==2) break;
                            end
                            if (mode==2) break;
                        end
                        if (mode==2) begin
                            expect_error(4);
                            break;
                        end
                        if (mode==7 || mode==10) begin
                            if (mode==7) while (!m_axis_tvalid) @(negedge aclk);
                            wr(0,8);
                            expect_error(5);
                            drain_aborted_record();
                            break;
                        end
                        for (int r=0;r<qn;r++) begin
                            for (int h=0;h<2;h++) begin
                                receive({33'b0,(r==qn-1 && h==1),1'(h),5'(r),6'(q),16'(job),2'd2},0);
                                for (int i=0;i<16;i++)
                                    receive(av_words[q][2*r+h][64*i +:64],i==15 && q==blocks-1 && r==qn-1 && h==1);
                            end
                        end
                    end
                    if (mode==0) begin
                        rd(4,status);
                        check(status[2:0]==3'b010 && irq,"job completion");
                        rd(20,status);
                        check(status!=0,"cycle count");
                    end
                end
            end
        end
        rd(16,status);
        check(status==job,"status job ID");
        $display("AXI JOB PASS job=%0d tokens=%0d mode=%0d reuse=%0d",job,tokens,mode,reuse);
    endtask

    initial begin
        int jobs;
        logic [31:0] data;
        repeat (5) @(negedge aclk);
        aresetn=1;
        test_coeff_loader();
        wr(8,32'h12345678);
        wr(8,32'hffeeccaa,4'b0101);
        rd(8,data);
        check(data==32'h12ee56aa,"WSTRB");
        rd(9,data,2'b10);
        wr(9,0,'1,2'b10);
        wr(8,32'h00010045);
        wr(12,0);
        wr(0,1);
        wr(8'h1c,1,'1,2'b10);
        send_beat(0,1);
        expect_error(8);
        wr(0,16);
        wr(0,1);
        send_beat(0,0,8'h7f);
        expect_error(8);
        wr(0,16);
        rd(4,data);
        check(data[6:0]==7'h20 && !irq,"soft reset");
        // A failed configuration may keep the core error level high.
        // The wrapper must report each rejection after software clears IRQ.
        wr(12,32'h80000000);
        repeat (2) begin
            wr(0,1);
            expect_error(2);
            wr(0,32);
            check(!irq,"clear after rejected configuration");
        end
        check($value$plusargs("VECTORS=%s",vector_path)==1,"missing vectors argument");
        fd=$fopen(vector_path,"r");
        check(fd!=0 && $fscanf(fd,"%d",jobs)==1,"open vectors");
        if ($test$plusargs("SMOKE")) jobs=1;
        for (int j=0;j<jobs;j++) run_job();
        if ($test$plusargs("SMOKE")) begin
            logic [31:0] resident_model;
            rd(12,resident_model);
            wr(0,32);
            wr(12,(resident_model | 32'h80000000) ^ 32'h00000001);
            wr(0,1);
            expect_error(2);
            wr(0,32);
            wr(12,resident_model | 32'h80000000);
            wr(0,1);
            rd(4,data);
            check(data[0] && !data[2],"original KV epoch accepted");
            wr(0,16);
            rd(4,data);
            check(data[6:0]==7'h20,"reset during LOAD");
            wr(0,1);
            expect_error(2);
        end
        coeff_status(1008,2);
        @(negedge aclk); aresetn=0;
        repeat (4) @(negedge aclk);
        aresetn=1;
        coeff_status(0,0);
        wr(0,1,'1,2'b10);
        $display("COEFF PASS persistence across jobs and hardware reset invalidation");
        $fclose(fd);
        $display("SHAPEGEMM AXI PASS jobs=%0d workspace=%0d",jobs,WORKSPACE_TILES);
        $finish;
    end

    initial begin
        repeat (20_000_000) @(posedge aclk);
        $fatal(1,"AXI watchdog");
    end
endmodule






