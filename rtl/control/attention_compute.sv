// Compute block: controller and datapath for one tile.
module attention_compute #(
    parameter int BR = 16,
    parameter int BC = 64,
    parameter int Q_AW = 32,
    parameter bit CAUSAL_MASK_ENABLE = 1'b1,
    parameter bit DUAL_DOT = 1'b1,
    parameter bit GROUPED_GQA = 1'b0
)(
    input logic clk, rst_n,

    input logic compute_start_i,
    output logic compute_ready_o,
    output logic compute_busy_o,
    output logic compute_done_o,
    output logic compute_error_o,
    output logic qk_overflow_o,
    output logic softmax_shift_overflow_o,
    output logic softmax_subtract_overflow_o,

    input logic [31:0] compute_q_abs_start_i,
    input logic [31:0] compute_q_context_start_i,
    input logic [31:0] compute_kv_abs_start_i,
    input logic [4:0] compute_q_valid_count_i,
    input logic [6:0] compute_kv_valid_count_i,
    input logic compute_first_tile_i,
    input logic compute_last_tile_i,

    output logic q_rd_en_o,
    output logic [3:0] q_rd_addr_o,
    input logic [255:0] q_rd_data_i,
    input logic [15:0] q_scale_i,
    input logic q_rd_valid_i,

    output logic q2_rd_en_o,
    output logic [3:0] q2_rd_addr_o,
    input logic [255:0] q2_rd_data_i,
    input logic [15:0] q2_scale_i,
    input logic q2_rd_valid_i,
    output logic k_rd_en_o,
    output logic [5:0] k_rd_addr_o,
    input logic [255:0] k_rd_data_i,
    input logic [15:0] k_scale_i,
    input logic k_rd_valid_i,

    output logic v_rd_en_o,
    output logic [5:0] v_rd_addr_o,
    input logic [255:0] v_rd_data_i,
    input logic [15:0] v_scale_i,
    input logic v_rd_valid_i,

    output logic score_valid_o,
    input logic score_ready_i,
    output logic score_ready_o,

    output logic [Q_AW-1:0] score_q_idx_o,
    output logic [Q_AW-1:0] score_k_idx_o,

    output logic [31:0] score_data_o,
    output logic [9:0] score_scale_o,
    output logic [15:0] score_bf16_o,

    output logic result_valid_o,
    input logic result_ready_i,

    output logic [Q_AW-1:0] result_q_idx_o,
    output logic [1023:0] result_bf16_o,
    output logic [23:0] perf_events_o
);

    logic tile_capture;
    logic collect_load;
    logic collect_advance;
    logic score_publish;
    logic exp_load;
    logic exp_req;
    logic exp_capture;
    logic prob_publish;
    logic pv_load;
    logic pv_init;
    logic pv_advance;
    logic pv_merge;
    logic norm_advance;
    logic row_wr;
    logic meta_rd;
    logic o_rd;
    logic norm_addr_sel;
    logic q_fetch;
    logic qk_start;
    logic qk_ready;
    logic qk_accept;
    logic prob_write;
    logic v_fetch;
    logic v_addr_next;
    logic issue_low;
    logic issue_high;
    logic mul_en;
    logic add_en;
    logic commit_low;
    logic commit_high;
    logic pv_value_capture;
    logic pv_commit_low;
    logic pv_commit_high;
    logic norm_in_valid;
    logic norm_out_ready;
    logic zero_result_sel;
    logic count_ok;
    logic score_wr_full;
    logic score_rd_full;
    logic prob_wr_full;
    logic prob_rd_full;
    logic banks_empty;
    logic row_empty;
    logic collect_last_score;
    logic collect_last_row;
    logic exp_last_sent;
    logic exp_last_recv;
    logic exp_first_out;
    logic pv_last;
    logic pv_old_valid;
    logic norm_last;
    logic norm_row_valid;
    logic last_tile;
    logic qk_valid;
    logic qk_bad;
    logic exp_valid;
    logic mul_valid_r;
    logic add_valid_r;
    logic add_high_r;
    logic merge_mode;
    logic norm_ready;
    logic norm_valid;

    attention_compute_controller u_controller (
        .clk(clk),
        .rst_n(rst_n),
        .compute_start_i(compute_start_i),
        .compute_ready_o(compute_ready_o),
        .compute_busy_o(compute_busy_o),
        .compute_done_o(compute_done_o),
        .compute_error_o(compute_error_o),
        .q_rd_valid_i(q_rd_valid_i),
        .q2_rd_valid_i(q2_rd_valid_i),
        .v_rd_valid_i(v_rd_valid_i),
        .score_valid_o(score_valid_o),
        .score_ready_i(score_ready_i),
        .score_ready_o(score_ready_o),
        .result_valid_o(result_valid_o),
        .result_ready_i(result_ready_i),
        .perf_events_o(perf_events_o),
        .tile_capture(tile_capture),
        .collect_load(collect_load),
        .collect_advance(collect_advance),
        .score_publish(score_publish),
        .exp_load(exp_load),
        .exp_req(exp_req),
        .exp_capture(exp_capture),
        .prob_publish(prob_publish),
        .pv_load(pv_load),
        .pv_init(pv_init),
        .pv_advance(pv_advance),
        .pv_merge(pv_merge),
        .norm_advance(norm_advance),
        .row_wr(row_wr),
        .meta_rd(meta_rd),
        .o_rd(o_rd),
        .norm_addr_sel(norm_addr_sel),
        .q_fetch(q_fetch),
        .qk_start(qk_start),
        .qk_ready(qk_ready),
        .qk_accept(qk_accept),
        .prob_write(prob_write),
        .v_fetch(v_fetch),
        .v_addr_next(v_addr_next),
        .issue_low(issue_low),
        .issue_high(issue_high),
        .mul_en(mul_en),
        .add_en(add_en),
        .commit_low(commit_low),
        .commit_high(commit_high),
        .pv_value_capture(pv_value_capture),
        .pv_commit_low(pv_commit_low),
        .pv_commit_high(pv_commit_high),
        .norm_in_valid(norm_in_valid),
        .norm_out_ready(norm_out_ready),
        .zero_result_sel(zero_result_sel),
        .count_ok(count_ok),
        .score_wr_full(score_wr_full),
        .score_rd_full(score_rd_full),
        .prob_wr_full(prob_wr_full),
        .prob_rd_full(prob_rd_full),
        .banks_empty(banks_empty),
        .row_empty(row_empty),
        .collect_last_score(collect_last_score),
        .collect_last_row(collect_last_row),
        .exp_last_sent(exp_last_sent),
        .exp_last_recv(exp_last_recv),
        .exp_first_out(exp_first_out),
        .pv_last(pv_last),
        .pv_old_valid(pv_old_valid),
        .norm_last(norm_last),
        .norm_row_valid(norm_row_valid),
        .last_tile(last_tile),
        .qk_valid(qk_valid),
        .qk_bad(qk_bad),
        .exp_valid(exp_valid),
        .mul_valid_r(mul_valid_r),
        .add_valid_r(add_valid_r),
        .add_high_r(add_high_r),
        .merge_mode(merge_mode),
        .norm_ready(norm_ready),
        .norm_valid(norm_valid)
    );

    attention_compute_datapath #(.BR(BR),.BC(BC),.Q_AW(Q_AW),.CAUSAL_MASK_ENABLE(CAUSAL_MASK_ENABLE),.DUAL_DOT(DUAL_DOT),.GROUPED_GQA(GROUPED_GQA)) u_datapath (
        .clk(clk),
        .rst_n(rst_n),
        .qk_overflow_o(qk_overflow_o),
        .softmax_shift_overflow_o(softmax_shift_overflow_o),
        .softmax_subtract_overflow_o(softmax_subtract_overflow_o),
        .compute_q_abs_start_i(compute_q_abs_start_i),
        .compute_q_context_start_i(compute_q_context_start_i),
        .compute_kv_abs_start_i(compute_kv_abs_start_i),
        .compute_q_valid_count_i(compute_q_valid_count_i),
        .compute_kv_valid_count_i(compute_kv_valid_count_i),
        .compute_first_tile_i(compute_first_tile_i),
        .compute_last_tile_i(compute_last_tile_i),
        .q_rd_en_o(q_rd_en_o),
        .q_rd_addr_o(q_rd_addr_o),
        .q_rd_data_i(q_rd_data_i),
        .q_scale_i(q_scale_i),
        .q2_rd_en_o(q2_rd_en_o),
        .q2_rd_addr_o(q2_rd_addr_o),
        .q2_rd_data_i(q2_rd_data_i),
        .q2_scale_i(q2_scale_i),
        .k_rd_en_o(k_rd_en_o),
        .k_rd_addr_o(k_rd_addr_o),
        .k_rd_data_i(k_rd_data_i),
        .k_scale_i(k_scale_i),
        .k_rd_valid_i(k_rd_valid_i),
        .v_rd_en_o(v_rd_en_o),
        .v_rd_addr_o(v_rd_addr_o),
        .v_rd_data_i(v_rd_data_i),
        .v_scale_i(v_scale_i),
        .score_q_idx_o(score_q_idx_o),
        .score_k_idx_o(score_k_idx_o),
        .score_data_o(score_data_o),
        .score_scale_o(score_scale_o),
        .score_bf16_o(score_bf16_o),
        .result_q_idx_o(result_q_idx_o),
        .result_bf16_o(result_bf16_o),
        .tile_capture(tile_capture),
        .collect_load(collect_load),
        .collect_advance(collect_advance),
        .score_publish(score_publish),
        .exp_load(exp_load),
        .exp_req(exp_req),
        .exp_capture(exp_capture),
        .prob_publish(prob_publish),
        .pv_load(pv_load),
        .pv_init(pv_init),
        .pv_advance(pv_advance),
        .pv_merge(pv_merge),
        .norm_advance(norm_advance),
        .row_wr(row_wr),
        .meta_rd(meta_rd),
        .o_rd(o_rd),
        .norm_addr_sel(norm_addr_sel),
        .q_fetch(q_fetch),
        .qk_start(qk_start),
        .qk_ready(qk_ready),
        .qk_accept(qk_accept),
        .prob_write(prob_write),
        .v_fetch(v_fetch),
        .v_addr_next(v_addr_next),
        .issue_low(issue_low),
        .issue_high(issue_high),
        .mul_en(mul_en),
        .add_en(add_en),
        .commit_low(commit_low),
        .commit_high(commit_high),
        .pv_value_capture(pv_value_capture),
        .pv_commit_low(pv_commit_low),
        .pv_commit_high(pv_commit_high),
        .norm_in_valid(norm_in_valid),
        .norm_out_ready(norm_out_ready),
        .zero_result_sel(zero_result_sel),
        .count_ok(count_ok),
        .score_wr_full(score_wr_full),
        .score_rd_full(score_rd_full),
        .prob_wr_full(prob_wr_full),
        .prob_rd_full(prob_rd_full),
        .banks_empty(banks_empty),
        .row_empty(row_empty),
        .collect_last_score(collect_last_score),
        .collect_last_row(collect_last_row),
        .exp_last_sent(exp_last_sent),
        .exp_last_recv(exp_last_recv),
        .exp_first_out(exp_first_out),
        .pv_last(pv_last),
        .pv_old_valid(pv_old_valid),
        .norm_last(norm_last),
        .norm_row_valid(norm_row_valid),
        .last_tile(last_tile),
        .qk_valid(qk_valid),
        .qk_bad(qk_bad),
        .exp_valid(exp_valid),
        .mul_valid_r(mul_valid_r),
        .add_valid_r(add_valid_r),
        .add_high_r(add_high_r),
        .merge_mode(merge_mode),
        .norm_ready(norm_ready),
        .norm_valid(norm_valid)
    );
endmodule
