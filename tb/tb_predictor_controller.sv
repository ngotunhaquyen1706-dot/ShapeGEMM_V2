`timescale 1ns/1ps
module tb_predictor_controller;
    logic clk=0;
    always #5 clk=~clk;
    logic rst,start;
    logic [6:0] num_groups;
    logic [14:0] lambda_q14;
    logic signed [23:0] delta_q12;
    logic dot_req;
    logic dot_ready=0;
    logic [5:0] dot_query,dot_key;
    logic score_valid;
    logic [11:0] score_tag;
    logic signed [23:0] score_in;
    logic [3:0] pending;
    logic [11:0] tags [0:3];
    int outstanding=0, peak=0;
    logic mask_wr_en;
    logic mask_clear, mask_row_done;
    logic [5:0] completed_query;
    logic [5:0] mask_query,mask_key;
    logic mask_keep,busy,done;
    logic [5:0] rd_query,rd_key;
    logic rd_keep;
    predictor_controller dut (.*);
    keep_mask_buffer mask_dut(.clk,.rst,.clear_all(mask_clear),.wr_en(mask_wr_en),
      .wr_query(mask_query),.wr_key(mask_key),.wr_keep(mask_keep),.rd_query,.rd_key,
      .rd_keep,.rd_row_query(rd_query),.rd_row(),.rd_row_ready(),.kept_block_count(),
      .row_done(mask_row_done),.done_query(completed_query));
    always_ff @(posedge clk) begin
        if (rst) begin pending<=0; outstanding<=0; peak<=0; end
        else begin
            pending <= {pending[2:0],dot_req && dot_ready};
            tags[0] <= {dot_query,dot_key};
            for (int i=1; i<4; i++) tags[i] <= tags[i-1];
            outstanding <= outstanding + int'(dot_req && dot_ready) - int'(score_valid);
            if (outstanding > peak) peak <= outstanding;
        end
    end
    assign score_valid = pending[3];
    assign score_tag = tags[3];
    assign score_in = score_tag == {6'd3,6'd1} ? 24'sd99 : 24'sd100;
    initial begin
        rst=1; start=0; num_groups=4; lambda_q14=0; delta_q12=0;
        rd_query=0; rd_key=0;
        repeat(2) @(negedge clk); rst=0;
        @(negedge clk); start=1;
        @(negedge clk); start=0;
        wait(dot_req);
        repeat(3) begin
            @(negedge clk);
            if (!dot_req || dot_query != 3 || dot_key != 0)
                $fatal(1,"request changed before ready");
        end
        dot_ready=1;
        wait(done); @(negedge clk); #1;
        if (peak != 3 || outstanding != 0) $fatal(1,"mandatory scores did not overlap");
        rd_query=3; rd_key=0; #1; if(!rd_keep) $fatal(1,"sink block not kept");
        rd_key=1; #1; if(rd_keep) $fatal(1,"below-threshold candidate kept");
        rd_key=2; #1; if(!rd_keep) $fatal(1,"previous block not kept");
        rd_key=3; #1; if(!rd_keep) $fatal(1,"diagonal block not kept");
        rd_query=1; rd_key=0; #1; if(!rd_keep) $fatal(1,"early query block should keep all causal");
        $display("PASS: predictor_controller sequencing and mask decisions");
        $finish;
    end
    initial begin #10000; $fatal(1,"controller timeout"); end
endmodule
