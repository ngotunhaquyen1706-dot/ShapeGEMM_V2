`timescale 1ns/1ps
module dot_product_engine (
    input logic clk, rst, start,
    output logic rd_en,
    output logic [1:0] rd_segment,
    input logic rd_valid,
    input logic [127:0] query_codes, key_codes,
    input logic result_ready,
    output logic busy, start_ready, done, invalid_codes,
    output logic signed [20:0] dot_result
);
    logic [2:0] requested;
    logic [1:0] accumulated;
    logic signed [20:0] accum;
    logic signed [15:0] products [0:15];
    logic signed [16:0] sum2 [0:7];
    logic signed [17:0] sum4 [0:3];
    logic signed [18:0] sum8 [0:1];
    logic signed [19:0] sum16, segment_sum;
    logic [15:0] invalid_lanes;
    logic segment_valid, segment_invalid, invalid_seen;
    logic finishing, result_slot_ready, accept;

    // The new vector can read segment zero on the edge that commits the
    // previous result. Hold the last partial sum if that result stalls.
    assign finishing = segment_valid && accumulated == 3;
    assign result_slot_ready = !done || result_ready;
    assign start_ready = !rst && (!busy || finishing) && result_slot_ready;
    assign accept = start && start_ready;
    assign rd_en = !rst && (accept || (busy && requested < 4));
    assign rd_segment = accept ? 2'd0 : requested[1:0];
    for (genvar i=0; i<16; i++) begin : lanes
        wire signed [7:0] q = query_codes[8*i +: 8];
        wire signed [7:0] k = key_codes[8*i +: 8];
        assign products[i] = q*k;
        assign invalid_lanes[i] = q == 8'h80 || k == 8'h80;
    end
    for (genvar i=0; i<8; i++) begin : tree2
        assign sum2[i] = products[2*i] + products[2*i+1];
    end
    for (genvar i=0; i<4; i++) begin : tree4
        assign sum4[i] = sum2[2*i] + sum2[2*i+1];
    end
    for (genvar i=0; i<2; i++) begin : tree8
        assign sum8[i] = sum4[2*i] + sum4[2*i+1];
    end
    assign sum16 = sum8[0] + sum8[1];

    always_ff @(posedge clk) begin
        if (rst) begin
            busy <= 0;
            done <= 0;
            invalid_codes <= 0;
            segment_valid <= 0;
        end else begin
            if (!finishing || result_slot_ready) segment_valid <= rd_valid && busy;
            if (rd_valid && busy) begin
                segment_sum <= sum16;
                segment_invalid <= |invalid_lanes;
            end
            if (done && result_ready) done <= 0;
            if (rd_en) requested <= requested + 1'b1;
            if (segment_valid && (!finishing || result_slot_ready)) begin
                invalid_seen <= invalid_seen || segment_invalid;
                accum <= accum + segment_sum;
                accumulated <= accumulated + 1'b1;
                if (accumulated == 3) begin
                    invalid_codes <= invalid_seen || segment_invalid;
                    dot_result <= (invalid_seen || segment_invalid) ? 21'sd0 : accum + segment_sum;
                    busy <= 0;
                    done <= 1;
                end
            end
            if (accept) begin
                busy <= 1;
                requested <= 1;
                accumulated <= 0;
                invalid_seen <= 0;
                accum <= 0;
            end
        end
    end
endmodule
