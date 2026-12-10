`timescale 1ns/1ps
module shapegemm_v2_axi_top #(
    parameter integer WORKSPACE_TILES = 64
) (
    input  logic aclk, aresetn,
    input  logic [7:0] s_axi_awaddr, s_axi_araddr,
    input  logic [2:0] s_axi_awprot, s_axi_arprot,
    input  logic s_axi_awvalid, s_axi_wvalid, s_axi_bready,
    output logic s_axi_awready, s_axi_wready, s_axi_bvalid,
    input  logic [31:0] s_axi_wdata,
    input  logic [3:0] s_axi_wstrb,
    output logic [1:0] s_axi_bresp,
    input  logic s_axi_arvalid, s_axi_rready,
    output logic s_axi_arready, s_axi_rvalid,
    output logic [31:0] s_axi_rdata,
    output logic [1:0] s_axi_rresp,
    input  logic [63:0] s_axis_tdata,
    input  logic [7:0] s_axis_tkeep,
    input  logic s_axis_tvalid, s_axis_tlast,
    output logic s_axis_tready,
    output logic [63:0] m_axis_tdata,
    output logic [7:0] m_axis_tkeep,
    output logic m_axis_tvalid, m_axis_tlast,
    input  logic m_axis_tready,
    output logic irq
);
    logic aw_pending, w_pending;
    logic [7:0] awaddr;
    logic [31:0] wdata;
    logic [3:0] wstrb;
    logic [31:0] config_job, config_model;
    logic [31:0] cycle_count;
    logic [15:0] status_job;
    logic done_sticky, error_sticky, core_error_seen;
    logic [3:0] status_error;
    logic cfg_ready, start_ready, av_start_ready, busy, done, error;
    logic [3:0] error_code;
    logic soft_reset, configure, start, av_start, abort_job, clear_status;
    logic reset_request, abort_request;
    logic write_fire, idle, config_ready, start_issued;
    logic [31:0] write_mask, command;

    localparam logic [10:0] COEFF_WORDS = 11'd1008;
    logic coeff_loading, coeff_table_valid, coeff_error;
    logic [10:0] coeff_word_count;
    logic coeff_begin, coeff_commit, coeff_commit_ok, coeff_abort;
    logic coeff_stream_ready, coeff_fire, coeff_bad_beat, coeff_wr_en;
    logic inference_stream_ready;

    typedef enum logic [1:0] {HEADER, PAYLOAD, PENDING} input_state_t;
    input_state_t input_state;
    logic [63:0] input_header;
    logic [255:0] input_payload;
    logic [1:0] input_index;
    logic [2:0] input_kind;
    logic input_final, input_fire, framing_error, deliver;
    logic rep_valid, rep_ready, operand_valid, operand_ready, a8_valid, a8_ready;

    logic keep_valid, qk_valid, av_valid, take_keep, take_qk, take_av;
    logic [63:0] keep_mask, output_header;
    logic [6:0] keep_count;
    logic [1023:0] qk_data, av_data, output_payload;
    logic [5:0] query_block, key_block, tile_index, chunk_index, batch_index, packed_tile_index;
    logic [4:0] token_row, av_row, output_index, output_last_index;
    logic qk_chunk_last, qk_query_last, qk_batch_last, av_half, av_last;
    logic output_active, output_eof, final_query;
    logic [6:0] query_blocks;

    assign idle = aresetn && cfg_ready && !output_active && input_state == HEADER;
    assign config_ready = idle && coeff_table_valid && !coeff_loading && !error_sticky && !done && !(error && !core_error_seen);
    assign irq = done_sticky || error_sticky;
    assign s_axi_awready = aresetn && !aw_pending && !s_axi_bvalid;
    assign s_axi_wready = aresetn && !w_pending && !s_axi_bvalid;
    assign s_axi_arready = aresetn && !s_axi_rvalid;
    assign write_fire = aw_pending && w_pending && !s_axi_bvalid;
    assign write_mask = {{8{wstrb[3]}}, {8{wstrb[2]}}, {8{wstrb[1]}}, {8{wstrb[0]}}};
    assign command = wdata & write_mask;
    assign configure = write_fire && awaddr == 0 && command == 1 && config_ready;
    // An early START is passed to the core so its missing-representative check runs.
    assign start = write_fire && awaddr == 0 && command == 2 &&
                   busy && !start_issued && input_state == HEADER && !error_sticky;
    assign av_start = write_fire && awaddr == 0 && command == 4 &&
                      av_start_ready && !output_active && input_state == HEADER && !error_sticky;
    assign abort_request = write_fire && awaddr == 0 && command == 8 && busy;
    assign reset_request = write_fire && awaddr == 0 && command == 16;
    assign clear_status = write_fire && awaddr == 0 && command == 32 && idle;

    assign coeff_begin = write_fire && awaddr == 8'h1c && command == 1 &&
                         idle && !coeff_loading && !soft_reset;
    assign coeff_commit = write_fire && awaddr == 8'h1c && command == 2 && coeff_loading;
    assign coeff_abort = write_fire && awaddr == 8'h1c && command == 4 && coeff_loading;
    assign coeff_stream_ready = aresetn && coeff_loading && !coeff_error &&
                                !reset_request && !soft_reset && !coeff_abort;
    assign coeff_fire = s_axis_tvalid && coeff_stream_ready;
    assign coeff_bad_beat = coeff_fire && (coeff_word_count == COEFF_WORDS ||
        s_axis_tkeep != 8'hff || s_axis_tdata[63:39] != 0 ||
        s_axis_tlast != (coeff_word_count == COEFF_WORDS - 1'b1));
    assign coeff_wr_en = coeff_fire && !coeff_bad_beat;
    assign coeff_commit_ok = coeff_commit && coeff_word_count == COEFF_WORDS &&
                             !coeff_error && !coeff_bad_beat;

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            coeff_loading <= 0;
            coeff_table_valid <= 0;
            coeff_error <= 0;
            coeff_word_count <= 0;
        end else if (coeff_loading && (reset_request || soft_reset || coeff_abort)) begin
            coeff_loading <= 0;
            coeff_table_valid <= 0;
            coeff_error <= 1;
        end else if (coeff_begin) begin
            coeff_loading <= 1;
            coeff_table_valid <= 0;
            coeff_error <= 0;
            coeff_word_count <= 0;
        end else if (coeff_commit) begin
            coeff_loading <= 0;
            coeff_table_valid <= coeff_commit_ok;
            coeff_error <= !coeff_commit_ok;
        end else if (coeff_bad_beat) begin
            coeff_error <= 1;
        end else if (coeff_wr_en) begin
            coeff_word_count <= coeff_word_count + 1'b1;
        end
    end

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            aw_pending <= 0;
            w_pending <= 0;
            s_axi_bvalid <= 0;
            s_axi_bresp <= 0;
            s_axi_rvalid <= 0;
            s_axi_rdata <= 0;
            s_axi_rresp <= 0;
            config_job <= 0;
            config_model <= 0;
        end else begin
            if (s_axi_awready && s_axi_awvalid) begin
                awaddr <= s_axi_awaddr;
                aw_pending <= 1;
            end
            if (s_axi_wready && s_axi_wvalid) begin
                wdata <= s_axi_wdata;
                wstrb <= s_axi_wstrb;
                w_pending <= 1;
            end
            if (s_axi_bvalid && s_axi_bready) s_axi_bvalid <= 0;
            if (write_fire) begin
                aw_pending <= 0;
                w_pending <= 0;
                s_axi_bvalid <= 1;
                s_axi_bresp <= 0;
                case (awaddr)
                    8'h00: if (!(command == 0 || configure || start ||
                                 av_start || abort_request || reset_request || clear_status))
                        s_axi_bresp <= 2'b10;
                    8'h08: if (idle)
                        config_job <= (config_job & ~write_mask) | command;
                    else s_axi_bresp <= 2'b10;
                    8'h0c: if (idle)
                        config_model <= (config_model & ~write_mask) | command;
                    else s_axi_bresp <= 2'b10;
                    8'h1c: if (!(command == 0 || coeff_begin || coeff_commit_ok || coeff_abort))
                        s_axi_bresp <= 2'b10;
                    default: s_axi_bresp <= 2'b10;
                endcase
            end
            if (s_axi_rvalid && s_axi_rready) s_axi_rvalid <= 0;
            if (s_axi_arvalid && s_axi_arready) begin
                s_axi_rvalid <= 1;
                s_axi_rresp <= 0;
                case (s_axi_araddr)
                    8'h04: s_axi_rdata <= {20'b0, status_error, 2'b0, config_ready,
                        av_start_ready && !output_active, start_ready,
                        error_sticky, done_sticky, busy || output_active};
                    8'h08: s_axi_rdata <= config_job;
                    8'h0c: s_axi_rdata <= config_model;
                    8'h10: s_axi_rdata <= {16'b0, status_job};
                    8'h14: s_axi_rdata <= cycle_count;
                    8'h18: s_axi_rdata <= 32'h0002_0001;
                    8'h20: s_axi_rdata <= {13'b0, coeff_word_count, 5'b0,
                        coeff_error, coeff_table_valid, coeff_loading};
                    default: begin
                        s_axi_rdata <= 0;
                        s_axi_rresp <= 2'b10;
                    end
                endcase
            end
        end
    end

    always_ff @(posedge aclk) begin
        if (!aresetn || soft_reset) begin
            done_sticky <= 0;
            error_sticky <= 0;
            status_error <= 0;
            core_error_seen <= 0;
            cycle_count <= 0;
            query_blocks <= 0;
            start_issued <= 0;
        end else begin
            core_error_seen <= error && !configure;
            if (start) start_issued <= 1;
            if (busy || output_active) cycle_count <= cycle_count + 1'b1;
            if (clear_status || configure) begin
                done_sticky <= 0;
                error_sticky <= 0;
                status_error <= 0;
            end
            if (configure) begin
                cycle_count <= 0;
                start_issued <= 0;
                query_blocks <= 7'(({1'b0, config_job[27:16]} + 13'd31) >> 5);
            end
            if (done) done_sticky <= 1;
            if (error && !core_error_seen && !framing_error && !error_sticky) begin
                error_sticky <= 1;
                status_error <= error_code;
            end
            if (framing_error) begin
                error_sticky <= 1;
                status_error <= 4'd8;
            end
        end
    end

    // The legacy compute array has an asynchronous reset. Keep AXI
    // handshakes and register decode out of its reset tree.
    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            abort_job <= 0;
            soft_reset <= 0;
        end else begin
            abort_job <= abort_request || framing_error;
            soft_reset <= reset_request;
        end
    end

    assign input_kind = input_header[2:0];
    assign input_final = input_index == ((input_kind == 0) ? 2'd1 : 2'd3);
    assign inference_stream_ready = aresetn && !coeff_loading && busy && !error && !error_sticky &&
                          input_state != PENDING;
    assign s_axis_tready = coeff_loading ? coeff_stream_ready : inference_stream_ready;
    assign input_fire = s_axis_tvalid && inference_stream_ready;
    assign framing_error = input_fire && (s_axis_tkeep != 8'hff ||
        (input_state == HEADER && s_axis_tdata[2:0] > 4) ||
        (s_axis_tlast && (input_state != PAYLOAD || !input_final)));
    assign deliver = input_state == PENDING && !error && !error_sticky && !soft_reset;
    assign rep_valid = deliver && input_kind == 0;
    assign operand_valid = deliver && input_kind >= 1 && input_kind <= 3;
    assign a8_valid = deliver && input_kind == 4;

    always_ff @(posedge aclk) begin
        if (!aresetn || soft_reset || abort_job || error) begin
            input_state <= HEADER;
            input_index <= 0;
        end else begin
            case (input_state)
                HEADER: if (input_fire) begin
                    input_header <= s_axis_tdata;
                    input_index <= 0;
                    input_state <= PAYLOAD;
                end
                PAYLOAD: if (input_fire) begin
                    input_payload[64*input_index +: 64] <= s_axis_tdata;
                    input_index <= input_index + 1'b1;
                    if (input_final) input_state <= PENDING;
                end
                PENDING: if ((rep_valid && rep_ready) || (operand_valid && operand_ready) ||
                             (a8_valid && a8_ready)) input_state <= HEADER;
                default: input_state <= HEADER;
            endcase
        end
    end

    assign final_query = {1'b0, query_block} + 7'd1 == query_blocks;
    assign take_keep = !output_active && keep_valid && !soft_reset;
    assign take_qk = !output_active && qk_valid && !soft_reset;
    assign take_av = !output_active && av_valid && !soft_reset;
    assign m_axis_tvalid = aresetn && output_active;
    assign m_axis_tkeep = 8'hff;
    assign m_axis_tlast = output_eof && output_index == output_last_index;
    assign m_axis_tdata = output_index == 0 ? output_header : output_payload[63:0];

    // Capture a complete record before releasing the core. An in-flight
    // record can finish even if software aborts or resets the core.
    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            output_active <= 0;
            output_index <= 0;
            output_eof <= 0;
            output_last_index <= 0;
        end else if (take_keep || take_qk || take_av) begin
            output_active <= 1;
            output_index <= 0;
            output_eof <= (take_qk && qk_query_last && final_query) ||
                          (take_av && av_last && final_query);
            output_last_index <= take_keep ? 5'd1 : 5'd16;
            if (take_keep) begin
                output_header <= {33'b0, keep_count, query_block, status_job, 2'd0};
                output_payload <= {960'b0, keep_mask};
            end else if (take_qk) begin
                output_header <= {2'b0, qk_batch_last, qk_query_last, qk_chunk_last, token_row,
                    packed_tile_index, batch_index, chunk_index, tile_index, key_block,
                    query_block, status_job, 2'd1};
                output_payload <= qk_data;
            end else begin
                output_header <= {33'b0, av_last, av_half, av_row, query_block, status_job, 2'd2};
                output_payload <= av_data;
            end
        end else if (m_axis_tvalid && m_axis_tready) begin
            output_index <= output_index + 1'b1;
            if (output_index != 0) output_payload <= {64'b0, output_payload[1023:64]};
            if (output_index == output_last_index) output_active <= 0;
        end
    end

    shapegemm_v2_top #(.WORKSPACE_TILES(WORKSPACE_TILES)) core (
        .coeff_table_valid, .coeff_wr_en, .coeff_wr_addr(coeff_word_count[9:0]),
        .coeff_wr_data(s_axis_tdata[38:0]),
        .clk(aclk), .rst(!aresetn || soft_reset),
        .cfg_valid(configure), .cfg_ready, .cfg_job(config_job[15:0]),
        .cfg_context(config_job[27:16]), .cfg_kv_epoch(config_model[15:0]),
        .cfg_layer(config_model[20:16]), .cfg_head(config_model[24:21]),
        .cfg_profile(config_model[26:25]), .cfg_kv_group({config_model[30:27], config_job[31:28]}),
        .cfg_reuse_kv(config_model[31]),
        .start, .abort_job, .av_start, .qk_done(), .av_start_ready,
        .host_mask_query(6'b0), .host_mask_valid(), .host_mask(),
        .start_ready, .busy, .done, .error, .error_code, .status_job,
        .rep_valid, .rep_ready, .rep_key(input_header[3]), .rep_block(input_header[9:4]),
        .rep_segment(input_header[11:10]), .rep_codes(input_payload[127:0]), .rep_scale(input_header[31:12]),
        .operand_valid, .operand_ready, .operand_kind(2'(input_kind - 3'd1)), .operand_data(input_payload),
        .keep_valid, .keep_ready(take_keep), .query_block, .keep_mask, .keep_count,
        .qk_valid, .qk_ready(take_qk), .qk_data, .key_block, .tile_index, .chunk_index,
        .batch_index, .packed_tile_index, .token_row, .query_tokens(), .key_tokens(),
        .qk_chunk_last, .qk_query_last, .qk_batch_last,
        .a8_valid, .a8_ready, .a8_job(input_header[18:3]), .a8_query(input_header[24:19]),
        .a8_key(input_header[30:25]), .a8_tile(input_header[36:31]), .a8_chunk(input_header[42:37]),
        .a8_batch(input_header[48:43]), .a8_row(input_header[53:49]), .a8_data(input_payload),
        .av_valid, .av_ready(take_av), .av_data, .av_row, .av_half, .av_last
    );
endmodule




