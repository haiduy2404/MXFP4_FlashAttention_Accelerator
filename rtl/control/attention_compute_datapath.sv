// Datapath of the compute block. Connects Collect, EXP, PV,
// the row state memory and output normalization.
module attention_compute_datapath #(parameter int BR=16, BC=64, Q_AW=32,
    parameter bit CAUSAL_MASK_ENABLE=1'b1, DUAL_DOT=1'b1, GROUPED_GQA=1'b0) (
    input logic clk,
    input logic rst_n,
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
    output logic q2_rd_en_o,
    output logic [3:0] q2_rd_addr_o,
    input logic [255:0] q2_rd_data_i,
    input logic [15:0] q2_scale_i,
    output logic k_rd_en_o,
    output logic [5:0] k_rd_addr_o,
    input logic [255:0] k_rd_data_i,
    input logic [15:0] k_scale_i,
    input logic k_rd_valid_i,
    output logic v_rd_en_o,
    output logic [5:0] v_rd_addr_o,
    input logic [255:0] v_rd_data_i,
    input logic [15:0] v_scale_i,
    output logic [Q_AW-1:0] score_q_idx_o,
    output logic [Q_AW-1:0] score_k_idx_o,
    output logic [31:0] score_data_o,
    output logic [9:0] score_scale_o,
    output logic [15:0] score_bf16_o,
    output logic [Q_AW-1:0] result_q_idx_o,
    output logic [1023:0] result_bf16_o,
    output logic count_ok,
    output logic score_wr_full,
    output logic score_rd_full,
    output logic prob_wr_full,
    output logic prob_rd_full,
    output logic banks_empty,
    output logic row_empty,
    output logic collect_last_score,
    output logic collect_last_row,
    output logic exp_last_sent,
    output logic exp_last_recv,
    output logic exp_first_out,
    output logic pv_last,
    output logic pv_old_valid,
    output logic norm_last,
    output logic norm_row_valid,
    output logic last_tile,
    output logic qk_valid,
    output logic qk_bad,
    output logic exp_valid,
    output logic mul_valid_r,
    output logic add_valid_r,
    output logic add_high_r,
    output logic merge_mode,
    output logic norm_ready,
    output logic norm_valid,
    input logic tile_capture,
    input logic collect_load,
    input logic collect_advance,
    input logic score_publish,
    input logic exp_load,
    input logic exp_req,
    input logic exp_capture,
    input logic prob_publish,
    input logic pv_load,
    input logic pv_init,
    input logic pv_advance,
    input logic pv_merge,
    input logic norm_advance,
    input logic row_wr,
    input logic meta_rd,
    input logic o_rd,
    input logic norm_addr_sel,
    input logic q_fetch,
    input logic qk_start,
    input logic qk_ready,
    input logic qk_accept,
    input logic prob_write,
    input logic v_fetch,
    input logic v_addr_next,
    input logic issue_low,
    input logic issue_high,
    input logic mul_en,
    input logic add_en,
    input logic commit_low,
    input logic commit_high,
    input logic pv_value_capture,
    input logic pv_commit_low,
    input logic pv_commit_high,
    input logic norm_in_valid,
    input logic norm_out_ready,
    input logic zero_result_sel
);
    logic [31:0] q_base;
    logic [31:0] ctx_base;
    logic [31:0] kv_base;
    logic [4:0] nq;
    logic [4:0] c_row;
    logic [4:0] norm_idx;
    logic [6:0] nk;
    logic [6:0] exp_sent;
    logic [6:0] exp_ri;
    logic [15:0] row_valid;
    logic [15:0] p_r;
    logic [15:0] tile_l;
    logic  s_wr;
    logic  s_rd;
    logic  p_wr;
    logic  p_rd;
    logic [57:0] score_fetch;
    logic [73:0] meta_out;
    logic [1023:0] o_out;
    logic [1023:0] tile_o;
    logic [143:0] score_desc_wr;
    logic [143:0] score_desc_rd;
    logic [101:0] prob_desc_wr;
    logic [101:0] prob_desc_rd;
    logic [101:0] pdesc_data;
    logic [3:0] prob_rd_row_id;

    attention_tile_config #(.GROUPED_GQA(GROUPED_GQA)) u_config (
        .clk(clk), .rst_n(rst_n), .tile_capture(tile_capture),
        .compute_q_abs_start_i(compute_q_abs_start_i), .compute_q_context_start_i(compute_q_context_start_i), .compute_kv_abs_start_i(compute_kv_abs_start_i),
        .compute_q_valid_count_i(compute_q_valid_count_i), .compute_kv_valid_count_i(compute_kv_valid_count_i), .compute_last_tile_i(compute_last_tile_i),
        .q_base(q_base), .ctx_base(ctx_base), .kv_base(kv_base),
        .nq(nq), .nk(nk), .last_tile(last_tile),
        .count_ok(count_ok)
    );

    attention_collect #(.Q_AW(Q_AW), .CAUSAL_MASK_ENABLE(CAUSAL_MASK_ENABLE), .DUAL_DOT(DUAL_DOT), .GROUPED_GQA(GROUPED_GQA)) u_collect (
        .clk(clk), .rst_n(rst_n), .tile_capture(tile_capture),
        .q_base(q_base), .kv_base(kv_base), .nq(nq),
        .nk(nk), .row_valid(row_valid), .meta_out(meta_out),
        .s_wr(s_wr), .s_rd(s_rd), .score_wr_full(score_wr_full),
        .exp_sent(exp_sent), .exp_ri(exp_ri), .exp_req(exp_req),
        .collect_load(collect_load), .collect_advance(collect_advance), .q_fetch(q_fetch),
        .qk_start(qk_start), .qk_ready(qk_ready), .qk_accept(qk_accept),
        .q_rd_data_i(q_rd_data_i), .q_scale_i(q_scale_i), .q2_rd_data_i(q2_rd_data_i),
        .q2_scale_i(q2_scale_i), .k_rd_valid_i(k_rd_valid_i), .k_rd_data_i(k_rd_data_i),
        .k_scale_i(k_scale_i), .c_row(c_row), .score_desc_wr(score_desc_wr),
        .score_fetch(score_fetch), .q_rd_en_o(q_rd_en_o), .q_rd_addr_o(q_rd_addr_o),
        .q2_rd_en_o(q2_rd_en_o), .q2_rd_addr_o(q2_rd_addr_o), .k_rd_en_o(k_rd_en_o),
        .k_rd_addr_o(k_rd_addr_o), .score_q_idx_o(score_q_idx_o), .score_k_idx_o(score_k_idx_o),
        .score_data_o(score_data_o), .score_scale_o(score_scale_o), .score_bf16_o(score_bf16_o),
        .qk_overflow_o(qk_overflow_o), .qk_valid(qk_valid), .qk_bad(qk_bad),
        .row_empty(row_empty), .collect_last_score(collect_last_score), .collect_last_row(collect_last_row)
    );

    attention_exp u_exp_stage (
        .clk(clk), .rst_n(rst_n), .tile_capture(tile_capture),
        .score_desc_rd(score_desc_rd), .score_fetch(score_fetch), .p_wr(p_wr),
        .p_rd(p_rd), .exp_load(exp_load), .exp_req(exp_req),
        .exp_capture(exp_capture), .prob_write(prob_write), .v_rd_en_o(v_rd_en_o),
        .v_rd_addr_o(v_rd_addr_o), .exp_sent(exp_sent), .exp_ri(exp_ri),
        .p_r(p_r), .prob_desc_wr(prob_desc_wr), .exp_valid(exp_valid),
        .softmax_shift_overflow_o(softmax_shift_overflow_o), .softmax_subtract_overflow_o(softmax_subtract_overflow_o), .exp_last_sent(exp_last_sent),
        .exp_last_recv(exp_last_recv), .exp_first_out(exp_first_out)
    );

    attention_pv u_pv_stage (
        .clk(clk), .rst_n(rst_n), .tile_capture(tile_capture),
        .prob_desc_rd(prob_desc_rd), .p_r(p_r), .o_out(o_out),
        .v_fetch(v_fetch), .v_addr_next(v_addr_next), .v_rd_data_i(v_rd_data_i),
        .v_scale_i(v_scale_i), .issue_low(issue_low), .issue_high(issue_high),
        .mul_en(mul_en), .add_en(add_en), .pv_value_capture(pv_value_capture),
        .pv_commit_low(pv_commit_low), .pv_commit_high(pv_commit_high), .pv_load(pv_load),
        .pv_init(pv_init), .pv_advance(pv_advance), .pv_merge(pv_merge),
        .v_rd_en_o(v_rd_en_o), .v_rd_addr_o(v_rd_addr_o), .tile_l(tile_l),
        .tile_o(tile_o), .pdesc_data(pdesc_data), .pv_last(pv_last),
        .pv_old_valid(pv_old_valid), .mul_valid_r(mul_valid_r), .add_valid_r(add_valid_r),
        .add_high_r(add_high_r), .merge_mode(merge_mode)
    );

    attention_context #(.Q_AW(Q_AW), .GROUPED_GQA(GROUPED_GQA)) u_context (
        .clk(clk), .rst_n(rst_n), .tile_capture(tile_capture),
        .q_base(q_base), .ctx_base(ctx_base), .nq(nq),
        .c_row(c_row), .prob_rd_row_id(prob_rd_row_id), .pdesc_data(pdesc_data),
        .tile_l(tile_l), .tile_o(tile_o), .row_wr(row_wr),
        .meta_rd(meta_rd), .o_rd(o_rd), .norm_addr_sel(norm_addr_sel),
        .norm_advance(norm_advance), .norm_in_valid(norm_in_valid), .norm_out_ready(norm_out_ready),
        .zero_result_sel(zero_result_sel), .meta_out(meta_out), .o_out(o_out),
        .norm_idx(norm_idx), .norm_last(norm_last), .norm_ready(norm_ready),
        .norm_valid(norm_valid), .result_q_idx_o(result_q_idx_o), .result_bf16_o(result_bf16_o)
    );

    attention_bank_manager u_bank (
        .clk(clk), .rst_n(rst_n), .tile_capture(tile_capture),
        .compute_first_tile_i(compute_first_tile_i), .score_publish(score_publish), .prob_publish(prob_publish),
        .row_wr(row_wr), .score_desc_wr(score_desc_wr), .prob_desc_wr(prob_desc_wr),
        .pdesc_data(pdesc_data), .norm_idx(norm_idx), .row_valid(row_valid),
        .s_wr(s_wr), .s_rd(s_rd), .p_wr(p_wr),
        .p_rd(p_rd), .score_desc_rd(score_desc_rd), .prob_desc_rd(prob_desc_rd),
        .prob_rd_row_id(prob_rd_row_id), .score_wr_full(score_wr_full), .score_rd_full(score_rd_full),
        .prob_wr_full(prob_wr_full), .prob_rd_full(prob_rd_full), .banks_empty(banks_empty),
        .norm_row_valid(norm_row_valid)
    );
endmodule

// Stores the position and size of the current tile and checks the counts.
module attention_tile_config #(parameter bit GROUPED_GQA=1'b0) (
    input logic  clk,
    input logic  rst_n,
    input logic  tile_capture,
    input logic [31:0] compute_q_abs_start_i,
    input logic [31:0] compute_q_context_start_i,
    input logic [31:0] compute_kv_abs_start_i,
    input logic [4:0] compute_q_valid_count_i,
    input logic [6:0] compute_kv_valid_count_i,
    input logic  compute_last_tile_i,
    output logic [31:0] q_base,
    output logic [31:0] ctx_base,
    output logic [31:0] kv_base,
    output logic [4:0] nq,
    output logic [6:0] nk,
    output logic  last_tile,
    output logic  count_ok
);
    logic count_q_gt,count_k_gt;
    comparator #(.WIDTH(5)) u_nq(.i_a(compute_q_valid_count_i),.i_b(5'd16),.i_unsigned(1'b1),.o_greater(count_q_gt),.o_less(),.o_equal());
    comparator #(.WIDTH(7)) u_nk(.i_a(compute_kv_valid_count_i),.i_b(7'd64),.i_unsigned(1'b1),.o_greater(count_k_gt),.o_less(),.o_equal());
    assign count_ok=(|compute_q_valid_count_i) && (|compute_kv_valid_count_i) && !count_q_gt && !count_k_gt &&
        (!GROUPED_GQA || compute_q_valid_count_i==5'd7 || compute_q_valid_count_i==5'd14);
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            q_base<=0;ctx_base<=0;kv_base<=0;nq<=0;nk<=0;last_tile<=0;
        end else if(tile_capture) begin
            q_base<=compute_q_abs_start_i;ctx_base<=compute_q_context_start_i;kv_base<=compute_kv_abs_start_i;
            nq<=compute_q_valid_count_i;nk<=compute_kv_valid_count_i;last_tile<=compute_last_tile_i;
        end
    end
endmodule

// Collect: computes one row of scores, applies the causal mask
// and keeps the maximum score of the row.
module attention_collect #(parameter int Q_AW=32, parameter bit CAUSAL_MASK_ENABLE=1'b1, parameter bit DUAL_DOT=1'b1, parameter bit GROUPED_GQA=1'b0) (
    input logic  clk,
    input logic  rst_n,
    input logic  tile_capture,
    input logic [31:0] q_base,
    input logic [31:0] kv_base,
    input logic [4:0] nq,
    input logic [6:0] nk,
    input logic [15:0] row_valid,
    input logic [73:0] meta_out,
    input logic  s_wr,
    input logic  s_rd,
    input logic  score_wr_full,
    input logic [6:0] exp_sent,
    input logic [6:0] exp_ri,
    input logic  exp_req,
    input logic  collect_load,
    input logic  collect_advance,
    input logic  q_fetch,
    input logic  qk_start,
    input logic  qk_ready,
    input logic  qk_accept,
    input logic [255:0] q_rd_data_i,
    input logic [15:0] q_scale_i,
    input logic [255:0] q2_rd_data_i,
    input logic [15:0] q2_scale_i,
    input logic  k_rd_valid_i,
    input logic [255:0] k_rd_data_i,
    input logic [15:0] k_scale_i,
    output logic [4:0] c_row,
    output logic [143:0] score_desc_wr,
    output logic [57:0] score_fetch,
    output logic  q_rd_en_o,
    output logic [3:0] q_rd_addr_o,
    output logic  q2_rd_en_o,
    output logic [3:0] q2_rd_addr_o,
    output logic  k_rd_en_o,
    output logic [5:0] k_rd_addr_o,
    output logic [Q_AW-1:0] score_q_idx_o,
    output logic [Q_AW-1:0] score_k_idx_o,
    output logic [31:0] score_data_o,
    output logic [9:0] score_scale_o,
    output logic [15:0] score_bf16_o,
    output logic  qk_overflow_o,
    output logic  qk_valid,
    output logic  qk_bad,
    output logic  row_empty,
    output logic  collect_last_score,
    output logic  collect_last_row
);
    (* ramstyle="M10K" *) logic [57:0] score_mem[0:127];
    logic [31:0] q_abs,k_abs;
    logic [32:0] causal_diff,causal_count;
    logic causal_short;
    logic [6:0] row_count,c_count,c_seen,c_seen_next;
    logic [4:0] q_off,c_row_next;
    logic [255:0] q1_hold,q2_hold;
    logic [15:0] q1s_hold,q2s_hold;
    logic [5:0] qk_kidx;
    logic [57:0] qk_payload,c_max;
    logic [73:0] c_old;
    logic c_old_valid,c_max_valid,new_gt;
    assign q_off=GROUPED_GQA ? {4'd0,(|c_row[4:3] || c_row[2:0]==3'd7)} : c_row;
    cla_adder #(.WIDTH(32)) u_qabs(.A(q_base),.B({27'd0,q_off}),.Cin(1'b0),.Sum(q_abs),.Cout());
    cla_adder #(.WIDTH(33)) u_diff(.A({1'b0,q_abs}),.B(~{1'b0,kv_base}),.Cin(1'b1),.Sum(causal_diff),.Cout());
    cla_adder #(.WIDTH(33)) u_ccount(.A(causal_diff),.B(33'd0),.Cin(1'b1),.Sum(causal_count),.Cout());
    comparator #(.WIDTH(33)) u_cshort(.i_a(causal_count),.i_b({26'd0,nk}),.i_unsigned(1'b1),.o_greater(),.o_less(causal_short),.o_equal());
    assign row_count=!CAUSAL_MASK_ENABLE ? nk : causal_diff[32] ? 7'd0 : causal_short ? causal_count[6:0] : nk;
    cla_adder #(.WIDTH(5)) u_cr(.A(c_row),.B(5'd0),.Cin(1'b1),.Sum(c_row_next),.Cout());
    cla_adder #(.WIDTH(7)) u_cs(.A(c_seen),.B(7'd0),.Cin(1'b1),.Sum(c_seen_next),.Cout());
    assign q_rd_en_o=q_fetch;
    assign q2_rd_en_o=q_rd_en_o;
    assign q_rd_addr_o=c_row[3:0];
    assign q2_rd_addr_o=q_rd_addr_o;
    blockwise_qk_stream #(.DUAL_DOT(DUAL_DOT)) u_qk(
        .clk,.rst_n,.start_i(qk_start),.count_i(c_count),
        .q1_i(q1_hold),.q2_i(q2_hold),.q1s_i(q1s_hold),.q2s_i(q2s_hold),
        .k_rd_en_o,.k_rd_addr_o,.k_rd_valid_i,.k_rd_data_i,.k_scale_i,
        .valid_o(qk_valid),.ready_i(qk_ready),.payload_o(qk_payload),.k_idx_o(qk_kidx),.error_o(qk_bad));

    assign score_data_o=qk_payload[57:26];
    assign score_scale_o=qk_payload[25:16];
    assign score_bf16_o=qk_payload[15:0];
    assign score_q_idx_o=q_abs;
    cla_adder #(.WIDTH(32)) u_kabs(.A(kv_base),.B({26'd0,qk_kidx}),.Cin(1'b0),.Sum(k_abs),.Cout());
    assign score_k_idx_o=k_abs;
    assign qk_overflow_o=qk_bad;
    blockwise_raw_gt u_max_cmp(.a(score_data_o),.a_scale(score_scale_o),.b(c_max[57:26]),.b_scale(c_max[25:16]),.gt(new_gt));
    assign row_empty = row_count==0;
    assign collect_last_score = c_seen_next==c_count;
    assign collect_last_row = c_row_next==nq;
    assign score_desc_wr={c_row[3:0],c_count,c_old_valid,c_old,c_max};
    always_ff @(posedge clk) begin
        if(qk_accept) score_mem[{s_wr,c_seen[5:0]}]<=qk_payload;
        if(exp_req && exp_sent!=0) score_fetch<=score_mem[{s_rd,exp_ri[5:0]}];
    end
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            c_row<=0;c_count<=0;c_seen<=0;c_old<=0;c_old_valid<=0;c_max<=0;c_max_valid<=0;
            q1_hold<=0;q2_hold<=0;q1s_hold<=0;q2s_hold<=0;
        end else if(tile_capture) begin
            c_row<=0;
        end else begin
            if(collect_load) begin
                q1_hold<=q_rd_data_i;q2_hold<=q2_rd_data_i;q1s_hold<=q_scale_i;q2s_hold<=q2_scale_i;
                c_count<=row_count;c_seen<=0;c_old_valid<=row_valid[c_row[3:0]];
                c_old<=row_valid[c_row[3:0]] ? meta_out : 74'd0;
                c_max<=row_valid[c_row[3:0]] ? {meta_out[57:26],meta_out[25:16],meta_out[73:58]} : 58'd0;
                c_max_valid<=row_valid[c_row[3:0]];
            end
            if(qk_accept) begin
                c_seen<=c_seen_next;
                if(!c_max_valid || new_gt) begin c_max<=qk_payload;c_max_valid<=1;end
            end
            if(collect_advance) c_row<=c_row_next;
        end
    end
endmodule

// EXP: computes exp(score - max) for each score of a row. The first value is alpha,
// used to rescale the old l and O when the maximum changes.
module attention_exp (
    input logic  clk,
    input logic  rst_n,
    input logic  tile_capture,
    input logic [143:0] score_desc_rd,
    input logic [57:0] score_fetch,
    input logic  p_wr,
    input logic  p_rd,
    input logic  exp_load,
    input logic  exp_req,
    input logic  exp_capture,
    input logic  prob_write,
    input logic  v_rd_en_o,
    input logic [5:0] v_rd_addr_o,
    output logic [6:0] exp_sent,
    output logic [6:0] exp_ri,
    output logic [15:0] p_r,
    output logic [101:0] prob_desc_wr,
    output logic  exp_valid,
    output logic  softmax_shift_overflow_o,
    output logic  softmax_subtract_overflow_o,
    output logic  exp_last_sent,
    output logic  exp_last_recv,
    output logic  exp_first_out
);
    typedef struct packed {
        logic [3:0] row_id;
        logic [6:0] count;
        logic old_valid;
        logic [73:0] old_meta;
        logic [57:0] maximum;
    } score_desc_t;
    score_desc_t ed;
    (* ramstyle="M10K" *) logic [15:0] p_mem[0:127];
    logic [6:0] exp_recv,exp_sent_next,exp_recv_next,exp_wi;
    logic delta_valid,delta_alpha,conv_valid,delta_force_zero;
    logic [31:0] delta_src_raw;
    logic [9:0] delta_src_scale;
    logic [15:0] delta_src_bf16,exp_x,exp_y,alpha_r;
    cla_adder #(.WIDTH(7)) u_es(.A(exp_sent),.B(7'd0),.Cin(1'b1),.Sum(exp_sent_next),.Cout());
    cla_adder #(.WIDTH(7)) u_er(.A(exp_recv),.B(7'd0),.Cin(1'b1),.Sum(exp_recv_next),.Cout());
    cla_adder #(.WIDTH(7)) u_ri(.A(exp_sent),.B(7'h7f),.Cin(1'b0),.Sum(exp_ri),.Cout());
    cla_adder #(.WIDTH(7)) u_wi(.A(exp_recv),.B(7'h7f),.Cin(1'b0),.Sum(exp_wi),.Cout());

    blockwise_delta_pipe u_delta(.clk,.rst_n,.valid_in(delta_valid),.force_zero(delta_force_zero),
        .src_raw(delta_src_raw),
        .src_scale(delta_src_scale),
        .src_bf16(delta_src_bf16),
        .max_raw(ed.maximum[57:26]),.max_scale(ed.maximum[25:16]),.max_bf16(ed.maximum[15:0]),
        .valid_out(conv_valid),.delta_out(exp_x),.shift_warning(softmax_shift_overflow_o),.subtract_warning(softmax_subtract_overflow_o));
    bf16_exp_taylor5 u_exp(.clk,.rst_n,.valid_in(conv_valid),.x_in(exp_x),.valid_out(exp_valid),.exp_out(exp_y));
    always_ff @(posedge clk) begin
        if(prob_write) p_mem[{p_wr,exp_wi[5:0]}]<=exp_y;
        if(v_rd_en_o) p_r<=p_mem[{p_rd,v_rd_addr_o}];
    end
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin delta_valid<=0; delta_alpha<=0; end
        else begin delta_valid<=exp_req; delta_alpha<=exp_sent==0; end
    end
    assign exp_last_sent = exp_sent==ed.count;
    assign exp_last_recv = exp_recv==ed.count;
    assign exp_first_out = exp_recv==0;
    assign delta_force_zero = delta_alpha && !ed.old_valid;
    assign delta_src_raw = delta_alpha ? ed.old_meta[57:26] : score_fetch[57:26];
    assign delta_src_scale = delta_alpha ? ed.old_meta[25:16] : score_fetch[25:16];
    assign delta_src_bf16 = delta_alpha ? ed.old_meta[73:58] : score_fetch[15:0];
    assign prob_desc_wr={ed.row_id,ed.count,ed.old_valid,ed.old_meta[15:0],ed.maximum,alpha_r};
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            ed<='0;exp_sent<=0;exp_recv<=0;alpha_r<=0;
        end else if(tile_capture) begin
        end else begin
            if(exp_load) begin ed<=score_desc_rd;exp_sent<=0;exp_recv<=0;alpha_r<=0;end
            if(exp_req) exp_sent<=exp_sent_next;
            if(exp_capture) begin if(exp_recv==0) alpha_r<=exp_y;exp_recv<=exp_recv_next;end
        end
    end
endmodule

// PV: multiplies each probability by V and accumulates the row output.
// Uses 32 lanes, so 64 elements need two passes.
module attention_pv (
    input logic  clk,
    input logic  rst_n,
    input logic  tile_capture,
    input logic [101:0] prob_desc_rd,
    input logic [15:0] p_r,
    input logic [1023:0] o_out,
    input logic  v_fetch,
    input logic  v_addr_next,
    input logic [255:0] v_rd_data_i,
    input logic [15:0] v_scale_i,
    input logic  issue_low,
    input logic  issue_high,
    input logic  mul_en,
    input logic  add_en,
    input logic  pv_value_capture,
    input logic  pv_commit_low,
    input logic  pv_commit_high,
    input logic  pv_load,
    input logic  pv_init,
    input logic  pv_advance,
    input logic  pv_merge,
    output logic  v_rd_en_o,
    output logic [5:0] v_rd_addr_o,
    output logic [15:0] tile_l,
    output logic [1023:0] tile_o,
    output logic [101:0] pdesc_data,
    output logic  pv_last,
    output logic  pv_old_valid,
    output logic  mul_valid_r,
    output logic  add_valid_r,
    output logic  add_high_r,
    output logic  merge_mode
);
    typedef struct packed {
        logic [3:0] row_id;
        logic [6:0] count;
        logic old_valid;
        logic [15:0] old_l;
        logic [57:0] maximum;
        logic [15:0] alpha;
    } prob_desc_t;
    prob_desc_t pdesc;
    logic [1023:0] old_o;
    logic l_capture;
    logic [6:0] pv_idx,pv_next;
    logic [1023:0] v_decoded,v_r;
    logic mul_high_r;
    logic [511:0] lane_src,lane_acc,lane_out;
    logic [15:0] factor,l_prod,l_term,l_result;
    cla_adder #(.WIDTH(7)) u_pvi(.A(pv_idx),.B(7'd0),.Cin(1'b1),.Sum(pv_next),.Cout());
    assign v_rd_en_o=v_fetch;
    assign v_rd_addr_o=v_addr_next ? pv_next[5:0] : pv_idx[5:0];
    mxfp4_to_bf16 u_v_convert(.v_data_i(v_rd_data_i),.v_scale_i(v_scale_i),.v_bf16_o(v_decoded));

    assign factor=merge_mode ? pdesc.alpha : p_r;
    assign lane_src=merge_mode ? (issue_high ? old_o[1023:512] : old_o[511:0]) : (issue_high ? v_r[1023:512] : v_decoded[511:0]);
    assign lane_acc=mul_high_r ? tile_o[1023:512] : tile_o[511:0];
    blockwise_pv32 u_pv32(.clk,.rst_n,.mul_en,.add_en,.factor,.operand(lane_src),.acc(lane_acc),.result(lane_out));
    bf16_mul u_l_scale(.a(pdesc.alpha),.b(pdesc.old_l),.y(l_prod));
    bf16_add_sub u_l_add(.clk,.rst_n,.capture_i(l_capture),.A(tile_l),.B(l_term),.S(1'b0),.result(l_result));
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin l_term<=0;mul_valid_r<=0;mul_high_r<=0;add_valid_r<=0;add_high_r<=0;end
        else begin
            mul_valid_r<=mul_en;mul_high_r<=issue_high;add_valid_r<=mul_valid_r;add_high_r<=mul_high_r;
            if(issue_low) l_term<=merge_mode ? l_prod : p_r;
        end
    end
    assign pv_last = pv_next==pdesc.count;
    assign pv_old_valid = pdesc.old_valid;
    assign l_capture = add_en && !mul_high_r;
    assign pdesc_data=pdesc;
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            pdesc<='0;pv_idx<=0;tile_l<=0;tile_o<=0;old_o<=0;v_r<=0;merge_mode<=0;
        end else if(tile_capture) begin
        end else begin
            if(pv_value_capture) v_r<=v_decoded;
            if(pv_commit_low) begin tile_o[511:0]<=lane_out;tile_l<=l_result;end
            if(pv_commit_high) tile_o[1023:512]<=lane_out;
            if(pv_load) pdesc<=prob_desc_rd;
            if(pv_init) begin old_o<=pdesc.old_valid ? o_out : '0;tile_o<=0;tile_l<=0;pv_idx<=0;merge_mode<=0;end
            if(pv_advance) pv_idx<=pv_next;
            if(pv_merge) merge_mode<=1;
        end
    end
endmodule

// Keeps max, l and O of every row between tiles.
module attention_context #(parameter int Q_AW=32, parameter bit GROUPED_GQA=1'b0) (
    input logic  clk,
    input logic  rst_n,
    input logic  tile_capture,
    input logic [31:0] q_base,
    input logic [31:0] ctx_base,
    input logic [4:0] nq,
    input logic [4:0] c_row,
    input logic [3:0] prob_rd_row_id,
    input logic [101:0] pdesc_data,
    input logic [15:0] tile_l,
    input logic [1023:0] tile_o,
    input logic  row_wr,
    input logic  meta_rd,
    input logic  o_rd,
    input logic  norm_addr_sel,
    input logic  norm_advance,
    input logic  norm_in_valid,
    input logic  norm_out_ready,
    input logic  zero_result_sel,
    output logic [73:0] meta_out,
    output logic [1023:0] o_out,
    output logic [4:0] norm_idx,
    output logic  norm_last,
    output logic  norm_ready,
    output logic  norm_valid,
    output logic [Q_AW-1:0] result_q_idx_o,
    output logic [1023:0] result_bf16_o
);
    typedef struct packed {
        logic [3:0] row_id;
        logic [6:0] count;
        logic old_valid;
        logic [15:0] old_l;
        logic [57:0] maximum;
        logic [15:0] alpha;
    } prob_desc_t;
    prob_desc_t pdesc;
    logic [73:0] meta_wr_data;
    logic [31:0] q_out_base,q_out_idx;
    logic [Q_AW-1:0] q_out_idx_w;
    assign q_out_idx_w = q_out_idx;
    logic [4:0] norm_next;
    logic [3:0] meta_addr,o_addr;
    logic [Q_AW-1:0] norm_q;
    logic [1023:0] norm_o;
    assign pdesc=pdesc_data;
    assign meta_addr=norm_addr_sel ? norm_idx[3:0] : c_row[3:0];
    assign o_addr=norm_addr_sel ? norm_idx[3:0] : prob_rd_row_id;
    attention_row_ram_slice #(.DEPTH(16),.WIDTH(74)) u_meta(
        .clk,.rd_en(meta_rd),.wr_en(row_wr),.rd_addr(meta_addr),.wr_addr(pdesc.row_id),
        .wr_data(meta_wr_data),.rd_data(meta_out));
    genvar d;
    generate for(d=0;d<32;d=d+1) begin : G_ROW_O
        attention_row_ram_slice #(.DEPTH(16),.WIDTH(32)) u_o(
            .clk,.rd_en(o_rd),.wr_en(row_wr),.rd_addr(o_addr),.wr_addr(pdesc.row_id),
            .wr_data(tile_o[d*32+:32]),.rd_data(o_out[d*32+:32]));
    end endgenerate
    cla_adder #(.WIDTH(5)) u_ni(.A(norm_idx),.B(5'd0),.Cin(1'b1),.Sum(norm_next),.Cout());
    cla_adder #(.WIDTH(32)) u_qout(.A(q_out_base),.B({27'd0,norm_idx}),.Cin(1'b0),.Sum(q_out_idx),.Cout());
    attention_output_normalize #(.Q_AW(Q_AW)) u_normalize(.clk,.rst_n,
        .in_valid(norm_in_valid),.in_ready(norm_ready),
        .q_idx_in(q_out_idx_w),.o_num_in(o_out),.l_final_in(meta_out[15:0]),
        .out_valid(norm_valid),.out_ready(norm_out_ready),.q_idx_out(norm_q),.o_final_out(norm_o));
    assign result_q_idx_o=zero_result_sel ? q_out_idx_w : norm_q;
    assign result_bf16_o=zero_result_sel ? '0 : norm_o;
    assign norm_last = norm_next==nq;
    assign meta_wr_data = {pdesc.maximum[15:0],pdesc.maximum[57:26],pdesc.maximum[25:16],tile_l};
    assign q_out_base = GROUPED_GQA ? ctx_base : q_base;
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            norm_idx<=0;
        end else if(tile_capture) begin
            norm_idx<=0;
        end else begin
            if(norm_advance) norm_idx<=norm_next;
        end
    end
endmodule

// Tracks which of the two score banks and two probability banks are full or free.
module attention_bank_manager (
    input logic  clk,
    input logic  rst_n,
    input logic  tile_capture,
    input logic  compute_first_tile_i,
    input logic  score_publish,
    input logic  prob_publish,
    input logic  row_wr,
    input logic [143:0] score_desc_wr,
    input logic [101:0] prob_desc_wr,
    input logic [101:0] pdesc_data,
    input logic [4:0] norm_idx,
    output logic [15:0] row_valid,
    output logic  s_wr,
    output logic  s_rd,
    output logic  p_wr,
    output logic  p_rd,
    output logic [143:0] score_desc_rd,
    output logic [101:0] prob_desc_rd,
    output logic [3:0] prob_rd_row_id,
    output logic  score_wr_full,
    output logic  score_rd_full,
    output logic  prob_wr_full,
    output logic  prob_rd_full,
    output logic  banks_empty,
    output logic  norm_row_valid
);
    typedef struct packed {
        logic [3:0] row_id;
        logic [6:0] count;
        logic old_valid;
        logic [73:0] old_meta;
        logic [57:0] maximum;
    } score_desc_t;
    typedef struct packed {
        logic [3:0] row_id;
        logic [6:0] count;
        logic old_valid;
        logic [15:0] old_l;
        logic [57:0] maximum;
        logic [15:0] alpha;
    } prob_desc_t;
    score_desc_t sd[0:1];
    prob_desc_t pd[0:1];
    prob_desc_t pdesc;
    logic [1:0] s_full,p_full;
    assign pdesc=pdesc_data;
    assign score_desc_rd=sd[s_rd];
    assign prob_desc_rd=pd[p_rd];
    assign prob_rd_row_id=pd[p_rd].row_id;
    assign score_wr_full = s_full[s_wr];
    assign score_rd_full = s_full[s_rd];
    assign prob_wr_full = p_full[p_wr];
    assign prob_rd_full = p_full[p_rd];
    assign banks_empty = s_full==0 && p_full==0;
    assign norm_row_valid = row_valid[norm_idx[3:0]];
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            row_valid<=0;s_full<=0;p_full<=0;s_wr<=0;s_rd<=0;p_wr<=0;p_rd<=0;
            sd[0]<='0;sd[1]<='0;pd[0]<='0;pd[1]<='0;
        end else if(tile_capture) begin
            if(compute_first_tile_i) row_valid<=0;
            s_full<=0;p_full<=0;s_wr<=0;s_rd<=0;p_wr<=0;p_rd<=0;
        end else begin
            if(score_publish) begin
                sd[s_wr]<=score_desc_wr;s_full[s_wr]<=1;s_wr<=~s_wr;
            end
            if(prob_publish) begin
                pd[p_wr]<=prob_desc_wr;
                p_full[p_wr]<=1;p_wr<=~p_wr;s_full[s_rd]<=0;s_rd<=~s_rd;
            end
            if(row_wr) begin row_valid[pdesc.row_id]<=1;p_full[p_rd]<=0;p_rd<=~p_rd;end
        end
    end
`ifndef SYNTHESIS
    always @(posedge clk) if(rst_n) begin
        if(prob_publish) assert(!p_full[p_wr] && s_full[s_rd]) else $fatal(1,"EXP bank ownership");
        if(row_wr) assert(p_full[p_rd]) else $fatal(1,"PV bank ownership");
    end
`endif
endmodule

// 32 lanes of BF16 multiply-add.
module blockwise_pv32 (
    input logic clk,rst_n,mul_en,add_en,
    input logic [15:0] factor,
    input logic [511:0] operand,acc,
    output logic [511:0] result
);
    genvar i;
    generate
        for (i=0; i<32; i=i+1) begin : G_LANE
            logic [15:0] product,product_r;
            bf16_mul u_mul (.a(factor),.b(operand[i*16+:16]),.y(product));
            always_ff @(posedge clk or negedge rst_n) begin
                if(!rst_n) product_r<=0;
                else if(mul_en) product_r<=product;
        end
        bf16_add_sub u_add (.clk,.rst_n,.capture_i(add_en),.A(acc[i*16+:16]),.B(product_r),.S(1'b0),.result(result[i*16+:16]));
        end
    endgenerate
endmodule

// Checks if score a > score b when they have different scales.
module blockwise_raw_gt (
    input  logic [31:0] a, b,
    input  logic [9:0]  a_scale, b_scale,
    output logic        gt
);
    logic [31:0] lead_a, lead_b;
    logic [31:0] norm_a, norm_b;
    logic [4:0]  pos_a, pos_b;
    logic [11:0] exp_a, exp_b;
    logic exp_gt, exp_lt, exp_eq, norm_gt;
    logic a_zero, b_zero, different_sign;
    logic same_sign_gt;

    assign lead_a = {a[30:0] ^ {31{a[31]}}, 1'b1};
    assign lead_b = {b[30:0] ^ {31{b[31]}}, 1'b1};

    priority_encoder_32bit_tree u_lod_a (
        .in_abs(lead_a), .leading_pos(pos_a), .valid()
    );
    priority_encoder_32bit_tree u_lod_b (
        .in_abs(lead_b), .leading_pos(pos_b), .valid()
    );

    sll32 u_na (
        .i_data(a), .i_shiftla({5'd0, ~pos_a}), .o_data(norm_a)
    );
    sll32 u_nb (
        .i_data(b), .i_shiftla({5'd0, ~pos_b}), .o_data(norm_b)
    );

    cla_adder #(.WIDTH(12)) u_ea (
        .A({{2{a_scale[9]}}, a_scale}), .B({7'd0, pos_a}),
        .Cin(1'b0), .Sum(exp_a), .Cout()
    );
    cla_adder #(.WIDTH(12)) u_eb (
        .A({{2{b_scale[9]}}, b_scale}), .B({7'd0, pos_b}),
        .Cin(1'b0), .Sum(exp_b), .Cout()
    );

    comparator #(.WIDTH(12)) u_e_cmp (
        .i_a(exp_a), .i_b(exp_b), .i_unsigned(1'b0),
        .o_greater(exp_gt), .o_less(exp_lt), .o_equal(exp_eq)
    );
    comparator #(.WIDTH(32)) u_m_cmp (
        .i_a(norm_a), .i_b(norm_b), .i_unsigned(1'b1),
        .o_greater(norm_gt), .o_less(), .o_equal()
    );

    assign a_zero = ~|a;
    assign b_zero = ~|b;
    assign different_sign = a[31] ^ b[31];
    assign same_sign_gt = exp_eq ? norm_gt : (a[31] ? exp_lt : exp_gt);
    assign gt = a_zero ? b[31] :
                b_zero ? !a[31] :
                different_sign ? !a[31] : same_sign_gt;
endmodule

// Computes score - max as BF16. Uses integer subtraction,
// and BF16 subtraction when the integer path would overflow.
module blockwise_delta_pipe (
    input logic clk,rst_n,valid_in,force_zero,
    input logic [31:0] src_raw,max_raw,
    input logic [9:0] src_scale,max_scale,
    input logic [15:0] src_bf16,max_bf16,
    output logic valid_out,
    output logic [15:0] delta_out,
    output logic shift_warning,subtract_warning
);
    logic [9:0] shift,common;
    logic src_gt,max_gt;
    logic [11:0] exponent_dist;
    logic [31:0] a_aligned,b_aligned,diff;
    logic shift_bad,sub_bad,identical,fallback;
    logic [15:0] raw_delta,bf_delta,bf_d1,bf_d2,bf_d3;
    logic [3:0] use_bf,zero_flag;
    softmax_scale_compare u_sc (.score_scale_r(src_scale),.max_scale_r(max_scale),.shift_amount(shift),.common_scale(common),.scale_score_gt(src_gt),.scale_max_gt(max_gt),.exponent_distance(exponent_dist));
    softmax_score_align u_align (.score_raw_r(src_raw),.max_raw_r(max_raw),.shift_amount_r(shift),.scale_score_gt_r(src_gt),.scale_max_gt_r(max_gt),.exponent_distance_r(exponent_dist),.score_aligned(a_aligned),.max_aligned(b_aligned),.score_gt_max(),.scores_equal(),.shift_bad(shift_bad));
    cla_adder #(.WIDTH(32)) u_sub (.A(a_aligned),.B(~b_aligned),.Cin(1'b1),.Sum(diff),.Cout());
    assign identical=src_raw==max_raw && src_scale==max_scale;
    assign sub_bad=(a_aligned[31]^b_aligned[31]) && (diff[31]^a_aligned[31]);
    assign fallback=!identical && (shift_bad || sub_bad);
    assign shift_warning=valid_in && !force_zero && !identical && shift_bad;
    assign subtract_warning=valid_in && !force_zero && !shift_bad && sub_bad;
    int32_to_bf16 u_conv (.clk,.rst_n,.valid_in,.int_score_in(identical ? 32'd0 : diff),.scale_in(common),.valid_out,.bf16_out(raw_delta));
    bf16_add_sub u_bf_delta (.clk,.rst_n,.capture_i(valid_in),.A(src_bf16),.B(max_bf16),.S(1'b1),.result(bf_delta));
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin use_bf<=0; zero_flag<=0; bf_d1<=0; bf_d2<=0; bf_d3<=0; end
        else begin
            use_bf<={use_bf[2:0],fallback}; zero_flag<={zero_flag[2:0],force_zero};
            bf_d1<=bf_delta; bf_d2<=bf_d1; bf_d3<=bf_d2;
        end
    end
    assign delta_out=zero_flag[3] ? 16'hff80 : use_bf[3] ? (bf_d3[15] ? bf_d3 : 16'd0) : raw_delta;
endmodule

// Reads K, runs the two dot products and streams scores through a FIFO.
module blockwise_qk_stream #(parameter bit DUAL_DOT=1'b1)(
    input logic clk,rst_n,start_i,
    input logic [6:0] count_i,
    input logic [255:0] q1_i,q2_i,
    input logic [15:0] q1s_i,q2s_i,
    output logic k_rd_en_o,
    output logic [5:0] k_rd_addr_o,
    input logic k_rd_valid_i,
    input logic [255:0] k_rd_data_i,
    input logic [15:0] k_scale_i,
    output logic valid_o,
    input logic ready_i,
    output logic [57:0] payload_o,
    output logic [5:0] k_idx_o,
    output logic error_o
);
    logic active,credit_ok;
    logic [6:0] requested,produced,retired,requested_next,produced_next,retired_next,window;
    logic [6:0] count_r;
    logic [31:0] raw_a,raw_b,sum_raw;
    logic [9:0] scale_a,scale_b,sum_scale;
    logic va,vb,err_a,err_b,merge_valid,merge_bad,add_bad;
    logic accept_out,cv,qk_start;
    logic [15:0] bf;
    logic [41:0] tag[0:3];
    logic [57:0] fifo[0:15];
    cla_adder #(.WIDTH(7)) u_req(.A(requested),.B(7'd0),.Cin(1'b1),.Sum(requested_next),.Cout());
    cla_adder #(.WIDTH(7)) u_prod(.A(produced),.B(7'd0),.Cin(1'b1),.Sum(produced_next),.Cout());
    cla_adder #(.WIDTH(7)) u_ret(.A(retired),.B(7'd0),.Cin(1'b1),.Sum(retired_next),.Cout());
    cla_adder #(.WIDTH(7)) u_window(.A(requested),.B(~retired),.Cin(1'b1),.Sum(window),.Cout());
    comparator #(.WIDTH(7)) u_credit(.i_a(window),.i_b(7'd12),.i_unsigned(1'b1),.o_greater(),.o_less(credit_ok),.o_equal());
    assign k_rd_en_o=active && !error_o && requested!=count_r && credit_ok;
    assign k_rd_addr_o=requested[5:0];
    assign valid_o=active && !error_o && produced!=retired;
    assign payload_o=fifo[retired[3:0]];
    assign k_idx_o=retired[5:0];
    assign accept_out=valid_o && ready_i;
    assign qk_start=k_rd_valid_i && active;
    qk_dot_product u_q1(.clk,.rst_n,.start(qk_start),
        .q1(q1_i[127:0]),.q2(q1_i[255:128]),.k1(k_rd_data_i[127:0]),.k2(k_rd_data_i[255:128]),
        .scale_q1(q1s_i[7:0]),.scale_q2(q1s_i[15:8]),.scale_k1(k_scale_i[7:0]),.scale_k2(k_scale_i[15:8]),
        .scaled_p1(),.scaled_p2(),.qk_score(raw_a),.qk_scale(scale_a),.done(va),.numeric_overflow_o(err_a));
    qk_dot_product u_q2(.clk,.rst_n,.start(qk_start),
        .q1(q2_i[127:0]),.q2(q2_i[255:128]),.k1(k_rd_data_i[127:0]),.k2(k_rd_data_i[255:128]),
        .scale_q1(q2s_i[7:0]),.scale_q2(q2s_i[15:8]),.scale_k1(k_scale_i[7:0]),.scale_k2(k_scale_i[15:8]),
        .scaled_p1(),.scaled_p2(),.qk_score(raw_b),.qk_scale(scale_b),.done(vb),.numeric_overflow_o(err_b));
    assign merge_valid=va && vb;

    dual_qk_score_add u_merge(.raw1_i(raw_a),.scale1_i(scale_a),.raw2_i(raw_b),.scale2_i(scale_b),
        .raw_o(sum_raw),.scale_o(sum_scale),.overflow_o(add_bad),.exponent_gap_o());
    assign merge_bad=err_a || err_b || add_bad;
    logic mv;
    logic [31:0] mr;
    logic [9:0] ms;
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin mv<=0;mr<=0;ms<=0;end
        else begin mv<=merge_valid && !merge_bad;if(merge_valid) begin mr<=sum_raw;ms<=sum_scale;end end
    end
    int32_to_bf16 u_convert(.clk,.rst_n,.valid_in(mv),.int_score_in(mr),.scale_in(ms),.valid_out(cv),.bf16_out(bf));
    always_ff @(posedge clk) begin
        tag[0]<={mr,ms};tag[1]<=tag[0];tag[2]<=tag[1];tag[3]<=tag[2];
        if(cv) fifo[produced[3:0]]<={tag[3],bf};
    end
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin active<=0;requested<=0;produced<=0;retired<=0;count_r<=0;error_o<=0;end
        else if(start_i) begin
            active<=1;requested<=0;produced<=0;retired<=0;count_r<=count_i;error_o<=0;
        end else begin
            if(k_rd_en_o) requested<=requested_next;
            if(cv) produced<=produced_next;
            if(accept_out) begin retired<=retired_next;if(retired_next==count_r) active<=0;end
            if((merge_valid && merge_bad) || (cv && bf[14:7]==8'hff)) error_o<=1;
        end
    end

endmodule

(* keep_hierarchy = "yes" *)
module attention_row_ram_slice #(parameter int DEPTH=16, WIDTH=32) (
    input logic clk, rd_en, wr_en,
    input logic [3:0] rd_addr, wr_addr,
    input logic [WIDTH-1:0] wr_data,
    output logic [WIDTH-1:0] rd_data
);
    (* ramstyle = "M10K" *) logic [WIDTH-1:0] mem [0:DEPTH-1];
    always_ff @(posedge clk) begin
        if (wr_en) mem[wr_addr] <= wr_data;
        if (rd_en) rd_data <= mem[rd_addr];
    end
endmodule
