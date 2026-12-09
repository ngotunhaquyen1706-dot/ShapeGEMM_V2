`timescale 1ns/1ps
// A fixed 32x32 pass through the legacy weight-stationary array.
// Each operand request reads one synchronous RAM word.
module shapegemm_operand_manager (
    input logic clk, rst, start,
    output logic read_weight, read_feature,
    output logic [4:0] read_index,
    input logic [255:0] weight_data, feature_data,
    output logic result_valid, result_last,
    output logic [1023:0] result_data
);
    typedef enum logic [2:0] {IDLE, ARM, WEIGHTS, FEATURES, DRAIN} state_t;
    state_t state;
    logic [4:0] index;
    logic valid_d, weight_d, last_d;
    wire [671:0] sum;

    assign read_weight = state == WEIGHTS;
    assign read_feature = state == FEATURES;
    assign read_index = index;

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            index <= 0;
            valid_d <= 0;
            weight_d <= 0;
            last_d <= 0;
        end else begin
            valid_d <= read_weight || read_feature;
            weight_d <= read_weight;
            last_d <= (read_weight || read_feature) && index == 31;
            case (state)
                IDLE: if (start) state <= ARM;
                ARM: state <= WEIGHTS;
                WEIGHTS, FEATURES: begin
                    index <= index + 1'b1;
                    if (index == 31) state <= read_weight ? FEATURES : DRAIN;
                end
                DRAIN: if (result_valid && result_last) state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end

    GemmComputeCore array_core (
        .i_clk(clk), .i_rst_n(!rst), .gemv_mode(1'b0), .o_weight_tile_loaded(),
        .i_load_weight_phase(state == ARM),
        .i_compute_stream_data(weight_d ? weight_data : feature_data),
        .i_compute_stream_valid(valid_d), .i_compute_stream_last(last_d),
        .o_partial_data(sum), .o_partial_valid(result_valid), .o_partial_last(result_last)
    );
    for (genvar lane=0; lane<32; lane=lane+1) begin : extend_sum
        assign result_data[32*lane +: 32] = {{11{sum[21*lane+20]}}, sum[21*lane +: 21]};
    end
endmodule
