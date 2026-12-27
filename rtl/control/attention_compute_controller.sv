// State machines of the compute block. Collect, EXP and PV each have
// their own FSM, so they can work on different rows at the same time.
module attention_compute_controller (
    input logic clk,
    input logic rst_n,
    input logic compute_start_i,
    output logic compute_ready_o,
    output logic compute_busy_o,
    output logic compute_done_o,
    output logic compute_error_o,
    input logic q_rd_valid_i,
    input logic q2_rd_valid_i,
    input logic v_rd_valid_i,
    output logic score_valid_o,
    input logic score_ready_i,
    output logic score_ready_o,
    output logic result_valid_o,
    input logic result_ready_i,
    output logic [23:0] perf_events_o,
    output logic tile_capture,
    output logic collect_load,
    output logic collect_advance,
    output logic score_publish,
    output logic exp_load,
    output logic exp_req,
    output logic exp_capture,
    output logic prob_publish,
    output logic pv_load,
    output logic pv_init,
    output logic pv_advance,
    output logic pv_merge,
    output logic norm_advance,
    output logic row_wr,
    output logic meta_rd,
    output logic o_rd,
    output logic norm_addr_sel,
    output logic q_fetch,
    output logic qk_start,
    output logic qk_ready,
    output logic qk_accept,
    output logic prob_write,
    output logic v_fetch,
    output logic v_addr_next,
    output logic issue_low,
    output logic issue_high,
    output logic mul_en,
    output logic add_en,
    output logic commit_low,
    output logic commit_high,
    output logic pv_value_capture,
    output logic pv_commit_low,
    output logic pv_commit_high,
    output logic norm_in_valid,
    output logic norm_out_ready,
    output logic zero_result_sel,
    input logic count_ok,
    input logic score_wr_full,
    input logic score_rd_full,
    input logic prob_wr_full,
    input logic prob_rd_full,
    input logic banks_empty,
    input logic row_empty,
    input logic collect_last_score,
    input logic collect_last_row,
    input logic exp_last_sent,
    input logic exp_last_recv,
    input logic exp_first_out,
    input logic pv_last,
    input logic pv_old_valid,
    input logic norm_last,
    input logic norm_row_valid,
    input logic last_tile,
    input logic qk_valid,
    input logic qk_bad,
    input logic exp_valid,
    input logic mul_valid_r,
    input logic add_valid_r,
    input logic add_high_r,
    input logic merge_mode,
    input logic norm_ready,
    input logic norm_valid
);
    typedef enum logic [2:0] {T_IDLE,T_RUN,T_NREQ,T_NSTART,T_NWAIT,T_NZERO,T_DONE,T_ERROR} top_state_t;
    typedef enum logic [2:0] {C_IDLE,C_LOAD,C_START,C_STREAM,C_PUBLISH,C_NEXT,C_DONE} collect_state_t;
    typedef enum logic [2:0] {E_IDLE,E_ISSUE,E_DRAIN,E_PUBLISH} exp_state_t;
    typedef enum logic [3:0] {P_IDLE,P_LOAD,P_REQ,P_LOW,P_HIGH,P_DRAIN,P_MBEGIN,P_MLOW,P_MHIGH,P_MDRAIN,P_WRITE} pv_state_t;
    top_state_t ts;
    collect_state_t cs;
    exp_state_t es;
    pv_state_t ps;

    assign tile_capture = ts==T_IDLE && compute_start_i;
    assign collect_load = ts==T_RUN && cs==C_LOAD && q_rd_valid_i && q2_rd_valid_i;
    assign collect_advance = ts==T_RUN && cs==C_NEXT;
    assign score_publish = ts==T_RUN && cs==C_PUBLISH;
    assign exp_load = ts==T_RUN && es==E_IDLE && score_rd_full && !prob_wr_full;
    assign exp_req = ts==T_RUN && es==E_ISSUE;
    assign exp_capture = ts==T_RUN && exp_valid;
    assign prob_publish = ts==T_RUN && es==E_PUBLISH;
    assign pv_load = ts==T_RUN && ps==P_IDLE && prob_rd_full;
    assign pv_init = ts==T_RUN && ps==P_LOAD;
    always_comb begin
        pv_advance = 1'b0;
        if(ts==T_RUN && ps==P_HIGH) begin
            if(pv_last) pv_advance = 1'b0;
            else pv_advance = 1'b1;
        end
    end
    assign pv_merge = ts==T_RUN && ps==P_MBEGIN;
    always_comb begin
        norm_advance = 1'b0;
        if((ts==T_NWAIT || ts==T_NZERO) && result_valid_o && result_ready_i) begin
            if(norm_last) norm_advance = 1'b0;
            else norm_advance = 1'b1;
        end
    end
    assign row_wr = ts==T_RUN && ps==P_WRITE;
    assign meta_rd = (ts==T_RUN && cs==C_IDLE && !score_wr_full) || ts==T_NREQ;
    assign o_rd = (ts==T_RUN && ps==P_IDLE && prob_rd_full) || ts==T_NREQ;
    assign norm_addr_sel = ts==T_NREQ;
    assign q_fetch = ts==T_RUN && cs==C_IDLE && !score_wr_full;
    assign qk_start = ts==T_RUN && cs==C_START;
    assign qk_ready = ts==T_RUN && cs==C_STREAM && score_ready_i;
    assign qk_accept = score_valid_o && score_ready_i;
    assign prob_write = exp_valid && !exp_first_out && ts==T_RUN;
    assign v_fetch = ts==T_RUN && (ps==P_REQ || (ps==P_HIGH && !pv_last));
    assign v_addr_next = ps==P_HIGH;
    assign issue_low = ts==T_RUN && ((ps==P_LOW && v_rd_valid_i) || ps==P_MLOW);
    assign issue_high = ts==T_RUN && (ps==P_HIGH || ps==P_MHIGH);
    assign mul_en = issue_low || issue_high;
    assign add_en = mul_valid_r;
    assign commit_low = add_valid_r && !add_high_r;
    assign commit_high = add_valid_r && add_high_r;
    assign pv_value_capture = ts==T_RUN && issue_low && !merge_mode;
    assign pv_commit_low = ts==T_RUN && commit_low;
    assign pv_commit_high = ts==T_RUN && commit_high;
    assign norm_in_valid = ts==T_NSTART && norm_row_valid;
    assign norm_out_ready = ts==T_NWAIT && result_ready_i;
    assign zero_result_sel = ts==T_NZERO;
    assign score_valid_o=ts==T_RUN && cs==C_STREAM && qk_valid;
    assign score_ready_o=qk_ready;
    assign result_valid_o=(ts==T_NWAIT && norm_valid) || ts==T_NZERO;
    assign compute_ready_o=ts==T_IDLE;
    assign compute_busy_o=ts!=T_IDLE;
    assign compute_done_o=ts==T_DONE;
    assign compute_error_o=ts==T_ERROR;
    always_comb begin
        perf_events_o='0;
        perf_events_o[3]=ts==T_RUN && cs==C_STREAM;
        perf_events_o[4]=es==E_ISSUE || es==E_DRAIN;
        perf_events_o[5]=mul_en || add_en || commit_low || commit_high;
        perf_events_o[6]=ts==T_NREQ || ts==T_NSTART || ts==T_NWAIT || ts==T_NZERO;
        perf_events_o[8]=qk_accept;
        perf_events_o[9]=row_wr;
        perf_events_o[10]=meta_rd;
        perf_events_o[11]=exp_req;
        perf_events_o[12]=exp_valid;
        perf_events_o[13]=ps==P_LOW && !v_rd_valid_i;
        perf_events_o[16]=qk_valid && !qk_ready;
        perf_events_o[18]=result_valid_o && result_ready_i;
        perf_events_o[19]=ps==P_MBEGIN;
        perf_events_o[23]=compute_done_o;
    end
    top_state_t ts_next;
    collect_state_t cs_next;
    exp_state_t es_next;
    pv_state_t ps_next;
    always_comb begin
        ts_next = ts; cs_next = cs; es_next = es; ps_next = ps;
        case(ts)
            T_IDLE: if(compute_start_i) begin
                cs_next =C_IDLE; es_next =E_IDLE; ps_next =P_IDLE;
                ts_next =count_ok ? T_RUN : T_ERROR;
            end
            T_RUN: begin
                case(cs)
                    C_IDLE: if(!score_wr_full) cs_next =C_LOAD;
                    C_LOAD: if(q_rd_valid_i && q2_rd_valid_i) cs_next =row_empty ? C_NEXT : C_START;
                    C_START: cs_next =C_STREAM;
                    C_STREAM: if(qk_accept && collect_last_score) cs_next =C_PUBLISH;
                    C_PUBLISH: cs_next =C_NEXT;
                    C_NEXT: cs_next =collect_last_row ? C_DONE : C_IDLE;
                    C_DONE: ;
                    default: ts_next =T_ERROR;
                endcase
                case(es)
                    E_IDLE: if(score_rd_full && !prob_wr_full) es_next =E_ISSUE;
                    E_ISSUE: if(exp_last_sent) es_next =E_DRAIN;
                    E_DRAIN: if(exp_valid && exp_last_recv) es_next =E_PUBLISH;
                    E_PUBLISH: es_next =E_IDLE;
                    default: ts_next =T_ERROR;
                endcase
                case(ps)
                    P_IDLE: if(prob_rd_full) ps_next =P_LOAD;
                    P_LOAD: ps_next =P_REQ;
                    P_REQ: ps_next =P_LOW;
                    P_LOW: if(v_rd_valid_i) ps_next =P_HIGH;
                    P_HIGH: if(pv_last) ps_next =P_DRAIN; else ps_next =P_LOW;
                    P_DRAIN: if(commit_high && !mul_valid_r) ps_next =pv_old_valid ? P_MBEGIN : P_WRITE;
                    P_MBEGIN: ps_next =P_MLOW;
                    P_MLOW: ps_next =P_MHIGH;
                    P_MHIGH: ps_next =P_MDRAIN;
                    P_MDRAIN: if(commit_high && !mul_valid_r) ps_next =P_WRITE;
                    P_WRITE: ps_next =P_IDLE;
                    default: ts_next =T_ERROR;
                endcase
                if(cs==C_DONE && banks_empty && es==E_IDLE && ps==P_IDLE) ts_next =last_tile ? T_NREQ : T_DONE;
                if(qk_bad) ts_next =T_ERROR;
            end
            T_NREQ: ts_next =T_NSTART;
            T_NSTART: if(!norm_row_valid) ts_next =T_NZERO; else if(norm_ready) ts_next =T_NWAIT;
            T_NWAIT,T_NZERO: if(result_valid_o && result_ready_i) begin
                if(norm_last) ts_next = T_DONE; else ts_next = T_NREQ;
            end
            T_DONE: ts_next =T_IDLE;
            T_ERROR: ts_next =T_ERROR;
            default: ts_next =T_ERROR;
        endcase
    end
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin ts<=T_IDLE; cs<=C_IDLE; es<=E_IDLE; ps<=P_IDLE; end
        else begin ts<=ts_next; cs<=cs_next; es<=es_next; ps<=ps_next; end
    end
endmodule
