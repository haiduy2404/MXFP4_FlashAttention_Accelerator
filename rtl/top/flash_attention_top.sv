// Accelerator core: scheduler, DMA reader, tile buffer and compute block.
module flash_attention_top #(
    parameter int BR = 16,
    parameter int BC = 64,
    parameter int Q_AW = 32,
    parameter bit CAUSAL_MASK_ENABLE = 1'b1,
    parameter bit DUAL_DOT = 1'b1,
    parameter bit GROUPED_GQA = 1'b0
)(
    input  logic clk, rst_n,
    input  logic abort_i,
    output logic drain_idle_o,
    input  logic job_start_i,
    output logic job_ready_o, job_busy_o, job_done_o, job_error_o,
    input  logic [31:0] q_data_base_i, q_scale_base_i,
    input  logic [31:0] k_data_base_i, k_scale_base_i,
    input  logic [31:0] v_data_base_i, v_scale_base_i,
    input  logic [31:0] q_token_count_i, kv_token_count_i,
    input  logic [31:0] q_position_base_i, kv_position_base_i,
    output logic [31:0] avm_read_address_o,
    output logic [31:0] avm_read_byteenable_o,
    output logic [7:0] avm_read_burstcount_o,
    output logic avm_read_o,
    input  logic avm_read_waitrequest_i,
    input  logic [255:0] avm_readdata_i,
    input  logic avm_readdatavalid_i,
    output logic compute_error_o,
    output logic qk_overflow_o,
    output logic softmax_shift_overflow_o,
    output logic softmax_subtract_overflow_o,

    output logic score_valid_o,
    input  logic score_ready_i,
    output logic [Q_AW-1:0] score_q_idx_o, score_k_idx_o,
    output logic [31:0] score_data_o,
    output logic [9:0] score_scale_o,
    output logic [15:0] score_bf16_o,

    output logic result_valid_o,
    input  logic result_ready_i,
    output logic [Q_AW-1:0] result_q_idx_o,
    output logic [1023:0] result_bf16_o,
    output logic [23:0] perf_events_o
);
    import dma_tile_pkg::*;

    dma_read_cmd_t cmd;
    logic cmd_valid, cmd_ready, dma_busy, dma_done, dma_error;
    dma_error_code_t dma_error_code;
    logic wr_en, wr_scale;
    logic [1:0] wr_tensor;
    logic [5:0] wr_token;
    logic [255:0] wr_data;
    logic [15:0] wr_scale_data;
    logic compute_valid, compute_ready, compute_done, compute_busy;
    logic [31:0] q_abs_start, kv_abs_start, q_context_start;
    logic scheduler_ready;
    wire compute_reset_n = rst_n && !abort_i;
    logic [4:0] q_valid_count;
    logic [6:0] kv_valid_count;
    logic first_kv_tile, last_kv_tile;
    logic kv_load_bank, kv_compute_bank;
    logic q_rd_en, q2_rd_en, k_rd_en, v_rd_en;
    logic [3:0] q_rd_addr, q2_rd_addr;
    logic [5:0] k_rd_addr, v_rd_addr;
    logic [255:0] q_data, q2_data, k_data, v_data;
    logic [15:0] q_scale, q2_scale, k_scale, v_scale;
    logic q_rd_valid, q2_rd_valid, k_rd_valid, v_rd_valid;
    logic scheduler_error;
    logic [23:0] compute_perf_events;
    always_comb begin
        perf_events_o = compute_perf_events;
        perf_events_o[1] = compute_busy;
        perf_events_o[2] = dma_busy;
        perf_events_o[14] = avm_read_o && avm_read_waitrequest_i;
        perf_events_o[17] = result_valid_o && !result_ready_i;
    end

    assign drain_idle_o = !dma_busy && !avm_read_o;
    assign job_ready_o = scheduler_ready && drain_idle_o && compute_ready && !abort_i;
    assign job_busy_o  = !job_ready_o;
    assign job_error_o = scheduler_error | compute_error_o;

    tile_scheduler #(
        .BR(BR), .BC(BC), .CAUSAL_MASK_ENABLE(CAUSAL_MASK_ENABLE), .GROUPED_GQA(GROUPED_GQA)
    ) u_scheduler (
        .clk, .rst_n,
        .abort_i, .compute_error_i(compute_error_o),
        .job_valid(job_start_i && job_ready_o), .job_ready(scheduler_ready),
        .q_data_base(q_data_base_i), .q_scale_base(q_scale_base_i),
        .k_data_base(k_data_base_i), .k_scale_base(k_scale_base_i),
        .v_data_base(v_data_base_i), .v_scale_base(v_scale_base_i),
        .q_token_count(q_token_count_i), .kv_token_count(kv_token_count_i),
        .q_position_base(q_position_base_i), .kv_position_base(kv_position_base_i),
        .cmd_valid, .cmd_ready, .cmd, .dma_done, .dma_error,
        .compute_valid, .compute_ready, .q_abs_start, .kv_abs_start, .q_context_start,
        .q_valid_count, .kv_valid_count, .first_kv_tile, .last_kv_tile,
        .compute_done, .kv_load_bank, .kv_compute_bank, .job_done(job_done_o), .job_error(scheduler_error)
    );

    avalon_dma_reader #(.BR(BR), .BC(BC)) u_dma_reader (
        .clk, .rst_n, .cmd_valid, .cmd_ready, .cmd, .dma_busy, .dma_done, .dma_error,
        .dma_error_code,
        .avm_address(avm_read_address_o), .avm_read(avm_read_o),
        .avm_byteenable(avm_read_byteenable_o),
        .avm_burstcount(avm_read_burstcount_o),
        .avm_waitrequest(avm_read_waitrequest_i),
        .avm_readdata(avm_readdata_i),
        .avm_readdatavalid(avm_readdatavalid_i),
        .buf_wr_en(wr_en), .buf_tensor(wr_tensor),
        .buf_scale(wr_scale), .buf_token(wr_token),
        .buf_data(wr_data), .buf_scale_data(wr_scale_data)
    );

    tile_buffer #(.BR(BR), .BC(BC)) u_tile_buffer (
        .clk, .rst_n,
        .wr_en, .kv_load_bank, .kv_compute_bank, .wr_tensor, .wr_scale, .wr_token,
        .wr_data, .wr_scale_data,
        .q_rd_en, .q2_rd_en, .k_rd_en, .v_rd_en,
        .q_rd_addr, .q2_rd_addr, .k_rd_addr, .v_rd_addr,
        .q_data, .q2_data, .k_data, .v_data,
        .q_scale, .q2_scale, .k_scale, .v_scale,
        .q_rd_valid, .q2_rd_valid, .k_rd_valid, .v_rd_valid
    );

    attention_compute #(
        .BR(BR), .BC(BC), .Q_AW(Q_AW),
        .CAUSAL_MASK_ENABLE(CAUSAL_MASK_ENABLE), .DUAL_DOT(DUAL_DOT), .GROUPED_GQA(GROUPED_GQA)
    ) u_compute (
        .clk, .rst_n(compute_reset_n),
        .compute_start_i(compute_valid),
        .compute_ready_o(compute_ready),
        .compute_busy_o(compute_busy),
        .compute_done_o(compute_done),
        .compute_error_o(compute_error_o),
        .qk_overflow_o(qk_overflow_o),
        .softmax_shift_overflow_o(softmax_shift_overflow_o),
        .softmax_subtract_overflow_o(softmax_subtract_overflow_o),
        .compute_q_abs_start_i(q_abs_start),
        .compute_q_context_start_i(q_context_start),
        .compute_kv_abs_start_i(kv_abs_start),
        .compute_q_valid_count_i(q_valid_count),
        .compute_kv_valid_count_i(kv_valid_count),
        .compute_first_tile_i(first_kv_tile),
        .compute_last_tile_i(last_kv_tile),
        .q_rd_en_o(q_rd_en), .q_rd_addr_o(q_rd_addr),
        .q_rd_data_i(q_data), .q_scale_i(q_scale), .q_rd_valid_i(q_rd_valid),
        .q2_rd_en_o(q2_rd_en), .q2_rd_addr_o(q2_rd_addr),
        .q2_rd_data_i(q2_data), .q2_scale_i(q2_scale), .q2_rd_valid_i(q2_rd_valid),
        .k_rd_en_o(k_rd_en), .k_rd_addr_o(k_rd_addr),
        .k_rd_data_i(k_data), .k_scale_i(k_scale), .k_rd_valid_i(k_rd_valid),
        .v_rd_en_o(v_rd_en), .v_rd_addr_o(v_rd_addr),
        .v_rd_data_i(v_data), .v_scale_i(v_scale), .v_rd_valid_i(v_rd_valid),
        .score_valid_o(score_valid_o),
        .score_ready_i(score_ready_i),
        .score_ready_o(),
        .score_q_idx_o(score_q_idx_o),
        .score_k_idx_o(score_k_idx_o),
        .score_data_o(score_data_o),
        .score_scale_o(score_scale_o),
        .score_bf16_o(score_bf16_o),
        .result_valid_o(result_valid_o),
        .result_ready_i(result_ready_i),
        .result_q_idx_o(result_q_idx_o),
        .result_bf16_o(result_bf16_o),
        .perf_events_o(compute_perf_events)
    );
endmodule
