`timescale 1ns/1ps
module shapegemm_v2_top #(
    parameter integer WORKSPACE_TILES = 64,
    parameter WORKSPACE_RAM_STYLE = "ultra"
) (
    input logic coeff_table_valid,
    input logic coeff_wr_en,
    input logic [9:0] coeff_wr_addr,
    input logic [38:0] coeff_wr_data,
    input logic clk, rst,
    input logic cfg_valid,
    output logic cfg_ready,
    input logic [15:0] cfg_job, cfg_kv_epoch,
    input logic [11:0] cfg_context,
    input logic [4:0] cfg_layer,
    input logic [3:0] cfg_head,
    input logic [1:0] cfg_profile,
    input logic [7:0] cfg_kv_group,
    input logic cfg_reuse_kv,
    input logic start, abort_job,
    input logic av_start,
    output logic qk_done, av_start_ready,
    input logic [5:0] host_mask_query,
    output logic host_mask_valid,
    output logic [63:0] host_mask,
    output logic start_ready, busy, done, error,
    output logic [3:0] error_code,
    output logic [15:0] status_job,
    input logic rep_valid, rep_key,
    output logic rep_ready,
    input logic [5:0] rep_block,
    input logic [1:0] rep_segment,
    input logic [127:0] rep_codes,
    input logic [19:0] rep_scale,
    input logic operand_valid,
    output logic operand_ready,
    input logic [1:0] operand_kind,
    input logic [255:0] operand_data,
    output logic keep_valid,
    input logic keep_ready,
    output logic [5:0] query_block,
    output logic [63:0] keep_mask,
    output logic [6:0] keep_count,
    output logic qk_valid,
    input logic qk_ready,
    output logic [1023:0] qk_data,
    output logic [5:0] key_block, tile_index, chunk_index,
    output logic [5:0] batch_index, packed_tile_index,
    output logic [4:0] token_row,
    output logic [5:0] query_tokens, key_tokens,
    output logic qk_chunk_last, qk_query_last, qk_batch_last,
    input logic a8_valid,
    output logic a8_ready,
    input logic [15:0] a8_job,
    input logic [5:0] a8_query, a8_key, a8_tile, a8_chunk, a8_batch,
    input logic [4:0] a8_row,
    input logic [255:0] a8_data,
    output logic av_valid,
    input logic av_ready,
    output logic [1023:0] av_data,
    output logic [4:0] av_row,
    output logic av_half, av_last
);
    localparam integer WA = 5 + ((WORKSPACE_TILES > 1) ? $clog2(WORKSPACE_TILES) : 0);
    typedef enum logic [4:0] {
        IDLE, CLEAR_REPS, LOAD, PREDICT, BATCH_INIT, PLAN, KEEP_ROW, WAIT_ROW, SCAN_CLEAR, SCAN,
        QK_START, QK_RUN, QK_READ, QK_SEND, WAIT_AV, A8_LOAD,
        AV_START, AV_RUN, AV_READ, AV_SEND
    } state_t;
    state_t state;

    logic [11:0] context_len, resident_context;
    logic [15:0] resident_epoch;
    logic [4:0] layer, resident_layer;
    logic [3:0] head;
    logic [1:0] profile;
    logic [7:0] kv_group, resident_group;
    logic reuse_kv, resident_valid;
    logic [6:0] blocks;
    logic [12:0] q_words, k_words, v_words, total_words, q_needed;
    logic [6:0] window_end;
    logic [4:0] q_window, load_window;
    logic rep_store_ready, pred_config, pred_done, mask_ready;
    logic [6:0] scheduled_count;
    logic scan_done;
    logic [6:0] tile, chunk_base, chunk_end, chunk_capacity, remaining_tiles;
    logic [5:0] batch_end, plan_query;
    logic [6:0] batch_count, row_offset, plan_count;
    logic plan_fits, plan_stop, replay_av;
    logic [5:0] qk_batch, row_batch [0:63];
    logic cancelled, compute_rst, rep_bad, rep_code_error;
    logic [5:0] slot;
    logic [4:0] stream_row, result_row, write_row, output_row;
    logic pass_half, output_half;
    logic wread, fread, result_valid, result_last, result_last_d, result_write;
    logic [4:0] read_index;
    logic [255:0] q_read [0:1];
    logic [255:0] k_read, v_read, features;
    logic [1023:0] result_data, result_d, prior_qk, prior_av [0:1], combined_qk, combined_av;
    logic [1023:0] workspace_data, workspace_write_data;
    logic [WA-1:0] workspace_rd_addr, workspace_wr_addr;
    logic workspace_rd, workspace_wr;
    logic q_write, k_write, v_write, a8_ok, av_phase;
    logic [31:0] forbidden_a8;
    logic reuse_match;
    logic [11:0] q_left, k_left;

    assign cfg_ready = !rst && state == IDLE;
    assign busy = state != IDLE;
    assign total_words = {blocks, 6'b0};
    // Each window owns four query blocks in one 256-word bank.
    // The QK row cursor releases banks irrespective of batch boundaries.
    assign q_window = {1'b0, query_block[5:2]};
    assign load_window = q_words[12:8];
    assign window_end = ({2'b00, q_window} + 7'd1) << 2;
    assign q_needed = {(blocks < window_end ? blocks : window_end), 6'b0};
    assign reuse_match = resident_valid && resident_context == cfg_context &&
        resident_layer == cfg_layer && resident_group == cfg_kv_group &&
        resident_epoch == cfg_kv_epoch;
    assign start_ready = state == LOAD && pred_config && q_words >= q_needed &&
        (reuse_kv || (k_words == total_words && v_words == total_words));
    assign cancelled = abort_job && busy;
    assign compute_rst = rst || cancelled;
    assign rep_ready = !cancelled && state == LOAD && rep_store_ready;
    assign rep_bad = {1'b0, rep_block} >= blocks || (rep_key && reuse_kv);
    assign qk_done = !cancelled && state == WAIT_AV;
    assign av_start_ready = qk_done;
    assign host_mask_valid = qk_done && mask_ready;
    assign host_mask = host_mask_valid ? keep_mask : '0;
    assign batch_index = replay_av ? row_batch[query_block] : qk_batch;
    always_comb begin
        operand_ready = 1'b0;
        if (!compute_rst && state != IDLE && state != CLEAR_REPS && state != WAIT_AV && !replay_av) begin
            case (operand_kind)
                0: operand_ready = q_words < total_words && load_window <= q_window + 5'd1;
                1: operand_ready = state == LOAD && !reuse_kv && k_words < total_words;
                2: operand_ready = state == LOAD && !reuse_kv && v_words < total_words;
                default: operand_ready = 1'b0;
            endcase
        end
    end
    assign q_write = operand_valid && operand_ready && operand_kind == 0;
    assign k_write = operand_valid && operand_ready && operand_kind == 1;
    assign v_write = operand_valid && operand_ready && operand_kind == 2;
    assign keep_valid = !cancelled && state == KEEP_ROW && mask_ready;
    assign qk_valid = !cancelled && state == QK_SEND;
    assign qk_data = workspace_data;
    assign token_row = stream_row;
    assign tile_index = tile[5:0];
    assign slot = 6'(row_offset + tile - chunk_base);
    assign packed_tile_index = slot;
    assign q_left = context_len - {1'b0, query_block, 5'b0};
    assign k_left = context_len - {1'b0, key_block, 5'b0};
    assign query_tokens = q_left >= 32 ? 6'd32 : q_left[5:0];
    assign key_tokens = k_left >= 32 ? 6'd32 : k_left[5:0];
    assign qk_chunk_last = qk_valid && stream_row == 31 && tile + 7'd1 == chunk_end;
    assign qk_query_last = qk_chunk_last && chunk_end == scheduled_count;
    assign qk_batch_last = qk_query_last && query_block == batch_end;
    assign a8_ready = !cancelled && state == A8_LOAD;
    assign av_valid = !cancelled && state == AV_SEND;
    assign av_row = output_row;
    assign av_half = output_half;
    assign av_last = av_valid && output_half && output_row + 6'd1 == query_tokens;
    assign av_data = prior_av[output_half];

    // Group whole upper rows. Only a standalone row uses multiple chunks.
    assign chunk_capacity = 7'(WORKSPACE_TILES);
    assign remaining_tiles = scheduled_count - chunk_base;
    assign chunk_end = remaining_tiles <= chunk_capacity ? scheduled_count : chunk_base + chunk_capacity;
    assign plan_count = (batch_count == 0 && keep_count > WORKSPACE_TILES) ?
        7'(WORKSPACE_TILES) : batch_count + keep_count;
    assign plan_fits = plan_count <= WORKSPACE_TILES;
    assign plan_stop = plan_query >= 31 ||
        {1'b0,plan_query} + 7'd1 == blocks || plan_count == WORKSPACE_TILES;
    assign av_phase = state == AV_START || state == AV_RUN;
    assign features = av_phase ? workspace_data[255:0] : q_read[query_block[2]];
    assign workspace_rd = state == QK_READ || (av_phase && fread);
    assign workspace_rd_addr = WA'({slot, (av_phase ? read_index : stream_row)});
    assign workspace_wr = !cancelled && ((result_write && state == QK_RUN && pass_half) ||
        (a8_ready && a8_valid && a8_ok));
    assign workspace_wr_addr = WA'({slot, (state == QK_RUN ? write_row : stream_row)});
    assign workspace_write_data = state == QK_RUN ? combined_qk : {768'b0, a8_data};

    for (genvar i=0; i<32; i=i+1) begin : lane
        wire [5:0] col = 6'(i);
        assign forbidden_a8[i] = a8_data[8*i+7] ||
            (({1'b0,stream_row} >= query_tokens || col >= key_tokens ||
               (query_block == key_block && col > {1'b0,stream_row})) &&
             a8_data[8*i +: 8] != 0);
        assign combined_qk[32*i +: 32] = $signed(result_d[32*i +: 32]) +
                                       $signed(prior_qk[32*i +: 32]);
        // The first tile initializes both halves even after a previous job.
        assign combined_av[32*i +: 32] = tile == 0 ? result_d[32*i +: 32] :
            $signed(result_d[32*i +: 32]) + $signed(prior_av[pass_half][32*i +: 32]);
    end
    assign a8_ok = a8_job == status_job && a8_query == query_block && a8_key == key_block &&
        a8_tile == tile_index && a8_chunk == chunk_index && a8_batch == batch_index &&
        a8_row == stream_row && !(|forbidden_a8);

    predictor_top predictor (
        .coeff_table_valid, .coeff_wr_en, .coeff_wr_addr, .coeff_wr_data,
        .clk, .rst, .abort_job(cancelled), .rep_wr_en(rep_valid && rep_ready && !rep_bad),
        .rep_wr_error(rep_code_error), .rep_wr_is_key(rep_key), .rep_wr_addr(rep_block), .rep_wr_segment(rep_segment), .rep_wr_codes(rep_codes),
        .rep_wr_scale(rep_scale), .start(start && start_ready && !cancelled), .num_groups(blocks),
        .profile, .layer, .head, .busy(), .done(pred_done), .config_valid(pred_config),
        .mask_rd_query(6'b0), .mask_rd_key(6'b0), .mask_rd_keep(),
        .mask_rd_row_query(state == WAIT_AV ? host_mask_query :
                           state == PLAN ? plan_query : query_block),
        .mask_rd_row(keep_mask), .mask_row_ready(mask_ready),
        .kept_block_count(keep_count), .rep_wr_ready(rep_store_ready),
        .clear_query_valid(state == CLEAR_REPS), .clear_key_valid(state == CLEAR_REPS && !reuse_kv),
        .rep_clear_ready()
    );
    shapegemm_sparse_scheduler scheduler (
        .clk, .clear(state == SCAN_CLEAR), .scan(state == SCAN), .query_block,
        .keep_mask, .tile(tile_index), .key_block, .scan_done, .tile_count(scheduled_count)
    );
    shapegemm_operand_manager operands (
        .clk, .rst(compute_rst), .start(state == QK_START || state == AV_START),
        .read_weight(wread), .read_feature(fread), .read_index,
        .weight_data(av_phase ? v_read : k_read), .feature_data(features),
        .result_valid, .result_last, .result_data
    );

    for (genvar bank=0; bank<2; bank=bank+1) begin : banks
        shapegemm_ram #(.ADDR(8)) q_bank (
            .clk, .wr(q_write && q_words[8] == 1'(bank)), .rd(fread && !av_phase && query_block[2] == 1'(bank)),
            .wr_addr(q_words[7:0]), .rd_addr({query_block[1:0], pass_half, read_index}),
            .wr_data(operand_data), .rd_data(q_read[bank])
        );
        shapegemm_ram #(.WIDTH(1024), .ADDR(5)) av_bank (
            .clk, .wr(!cancelled && result_write && state == AV_RUN && pass_half == 1'(bank)),
            .rd((state == AV_READ && output_half == 1'(bank)) ||
                (state == AV_RUN && result_valid && pass_half == 1'(bank) && tile != 0)),
            .wr_addr(write_row), .rd_addr(state == AV_READ ? output_row : result_row),
            .wr_data(combined_av), .rd_data(prior_av[bank])
        );
    end
    shapegemm_ram #(.ADDR(12)) k_resident (
        .clk, .wr(k_write), .rd(wread && !av_phase), .wr_addr(k_words[11:0]),
        .rd_addr({key_block, pass_half, read_index}), .wr_data(operand_data), .rd_data(k_read)
    );
    shapegemm_ram #(.ADDR(12)) v_resident (
        .clk, .wr(v_write), .rd(wread && av_phase), .wr_addr(v_words[11:0]),
        .rd_addr({key_block, pass_half, read_index}), .wr_data(operand_data), .rd_data(v_read)
    );
    shapegemm_ram #(.WIDTH(1024), .ADDR(WA),
                    .STYLE(WORKSPACE_TILES == 64 ? WORKSPACE_RAM_STYLE : "block")) workspace (
        .clk, .wr(workspace_wr), .rd(workspace_rd), .wr_addr(workspace_wr_addr),
        .rd_addr(workspace_rd_addr), .wr_data(workspace_write_data), .rd_data(workspace_data)
    );
    shapegemm_ram #(.WIDTH(1024), .ADDR(5)) qk_partial (
        .clk, .wr(!cancelled && result_write && state == QK_RUN && !pass_half),
        .rd(state == QK_RUN && result_valid && pass_half), .wr_addr(write_row),
        .rd_addr(result_row), .wr_data(result_d), .rd_data(prior_qk)
    );

    always_ff @(posedge clk) begin
        if (compute_rst) begin
            result_row <= 0;
            result_write <= 0;
            result_last_d <= 0;
        end else begin
            // Register the new result alongside the synchronous read of its old sum.
            result_write <= result_valid;
            result_last_d <= result_valid && result_last;
            if (result_valid) begin
                result_d <= result_data;
                write_row <= result_row;
                result_row <= result_row + 1'b1;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            resident_valid <= 0;
            done <= 0;
            error <= 0;
            error_code <= 0;
            status_job <= 0;
            query_block <= 0;
            tile <= 0;
            chunk_base <= 0;
            chunk_index <= 0;
            qk_batch <= 0;
            batch_end <= 0;
            plan_query <= 0;
            batch_count <= 0;
            row_offset <= 0;
            replay_av <= 0;
            stream_row <= 0;
            pass_half <= 0;
            output_row <= 0;
            output_half <= 0;
            q_words <= 0;
            k_words <= 0;
            v_words <= 0;
        end else if (cancelled) begin
            error <= 1;
            error_code <= 5;
            done <= 0;
            state <= IDLE;
        end else begin
            done <= 0;
            if (q_write) q_words <= q_words + 1'b1;
            if (k_write) k_words <= k_words + 1'b1;
            if (v_write) v_words <= v_words + 1'b1;

            case (state)
                IDLE: if (cfg_valid && coeff_table_valid) begin
                    error <= 0;
                    error_code <= 0;
                    status_job <= cfg_job;
                    if (cfg_context == 0 || cfg_context > 2048 ||
                        cfg_layer >= 24 || cfg_head >= 14 || cfg_profile >= 3) begin
                        error <= 1;
                        error_code <= 1;
                    end else if (cfg_reuse_kv && !reuse_match) begin
                        error <= 1;
                        error_code <= 2;
                    end else begin
                        context_len <= cfg_context;
                        blocks <= 7'((cfg_context + 12'd31) >> 5);
                        layer <= cfg_layer;
                        head <= cfg_head;
                        profile <= cfg_profile;
                        kv_group <= cfg_kv_group;
                        reuse_kv <= cfg_reuse_kv;
                        if (!cfg_reuse_kv) begin
                            resident_valid <= 0;
                            resident_epoch <= cfg_kv_epoch;
                        end
                        q_words <= 0;
                        k_words <= 0;
                        v_words <= 0;
                        query_block <= 0;
                        qk_batch <= 0;
                        replay_av <= 0;
                        state <= CLEAR_REPS;
                    end
                end
                CLEAR_REPS: state <= LOAD;
                LOAD: begin
                    if ((start && !start_ready) || (rep_valid && rep_ready && (rep_bad || rep_code_error))) begin
                        error <= 1;
                        error_code <= 3;
                        state <= IDLE;
                    end else if (start && start_ready) begin
                        resident_valid <= 1;
                        resident_context <= context_len;
                        resident_layer <= layer;
                        resident_group <= kv_group;
                        state <= PREDICT;
                    end
                end
                PREDICT: if (pred_done) state <= BATCH_INIT;
                BATCH_INIT: begin
                    batch_end <= query_block;
                    plan_query <= query_block;
                    batch_count <= 0;
                    row_offset <= 0;
                    state <= PLAN;
                end
                PLAN: begin
                    if (mask_ready && !plan_fits) state <= KEEP_ROW;
                    else if (mask_ready) begin
                        batch_end <= plan_query;
                        batch_count <= plan_count;
                        plan_query <= plan_query + 1'b1;
                        if (plan_stop) state <= KEEP_ROW;
                    end
                end
                KEEP_ROW: if (keep_valid && keep_ready) begin
                    row_batch[query_block] <= qk_batch;
                    state <= WAIT_ROW;
                end
                WAIT_ROW: if (q_words >= q_needed) state <= SCAN_CLEAR;
                SCAN_CLEAR: if (mask_ready) state <= SCAN;
                SCAN: if (scan_done && mask_ready) begin
                    tile <= 0;
                    chunk_base <= 0;
                    chunk_index <= 0;
                    pass_half <= 0;
                    stream_row <= 0;
                    state <= replay_av ? A8_LOAD : QK_START;
                end
                QK_START: state <= QK_RUN;
                QK_RUN: if (result_last_d) begin
                    pass_half <= !pass_half;
                    if (!pass_half) state <= QK_START;
                    else if (tile + 7'd1 < chunk_end) begin
                        tile <= tile + 1'b1;
                        state <= QK_START;
                    end else begin
                        tile <= chunk_base;
                        state <= QK_READ;
                    end
                end
                QK_READ: state <= QK_SEND;
                QK_SEND: if (qk_ready) begin
                    stream_row <= stream_row + 1'b1;
                    if (qk_query_last) begin
                        if (qk_batch_last) begin
                            if ({1'b0,query_block} + 7'd1 == blocks) state <= WAIT_AV;
                            else begin
                                query_block <= query_block + 1'b1;
                                qk_batch <= qk_batch + 1'b1;
                                state <= BATCH_INIT;
                            end
                        end else begin
                            query_block <= query_block + 1'b1;
                            row_offset <= row_offset + scheduled_count;
                            state <= KEEP_ROW;
                        end
                    end else if (qk_chunk_last) begin
                        tile <= chunk_end;
                        chunk_base <= chunk_end;
                        chunk_index <= chunk_index + 1'b1;
                        state <= QK_START;
                    end else begin
                        if (stream_row == 31) tile <= tile + 1'b1;
                        state <= QK_READ;
                    end
                end
                WAIT_AV: if (av_start && av_start_ready) begin
                    query_block <= 0;
                    row_offset <= 0;
                    replay_av <= 1;
                    state <= SCAN_CLEAR;
                end
                A8_LOAD: if (a8_valid && !a8_ok) begin
                    error <= 1;
                    error_code <= 4;
                    state <= IDLE;
                end else if (a8_valid) begin
                    stream_row <= stream_row + 1'b1;
                    if (stream_row == 31) begin
                        if (tile + 7'd1 == chunk_end) begin
                            tile <= chunk_base;
                            state <= AV_START;
                        end else tile <= tile + 1'b1;
                    end
                end
                AV_START: state <= AV_RUN;
                AV_RUN: if (result_last_d) begin
                    pass_half <= !pass_half;
                    if (!pass_half) state <= AV_START;
                    else if (tile + 7'd1 < chunk_end) begin
                        tile <= tile + 1'b1;
                        state <= AV_START;
                    end else if (chunk_end < scheduled_count) begin
                        tile <= chunk_end;
                        chunk_base <= chunk_end;
                        chunk_index <= chunk_index + 1'b1;
                        state <= A8_LOAD;
                    end else begin
                        output_row <= 0;
                        output_half <= 0;
                        state <= AV_READ;
                    end
                end
                AV_READ: state <= AV_SEND;
                AV_SEND: if (av_ready) begin
                    if (av_last) begin
                        if ({1'b0,query_block} + 7'd1 == blocks) begin
                            done <= 1;
                            state <= IDLE;
                        end else begin
                            query_block <= query_block + 1'b1;
                            state <= SCAN_CLEAR;
                        end
                    end else begin
                        output_half <= !output_half;
                        if (output_half) output_row <= output_row + 1'b1;
                        state <= AV_READ;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
