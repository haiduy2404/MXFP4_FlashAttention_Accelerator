// Splits a job into tiles. Sends DMA commands for Q, K, V and starts the compute block.
module tile_scheduler #(
    parameter int BR=16, BC=64,
    parameter bit CAUSAL_MASK_ENABLE = 1'b1,
    parameter bit GROUPED_GQA = 1'b0
)(
    input logic clk, rst_n,
    input logic abort_i, compute_error_i,
    input logic job_valid,
    output logic job_ready,
    input logic [31:0] q_data_base, q_scale_base,
    input logic [31:0] k_data_base, k_scale_base,
    input logic [31:0] v_data_base, v_scale_base,
    input logic [31:0] q_token_count, kv_token_count,
    input logic [31:0] q_position_base, kv_position_base,
    output logic cmd_valid,
    input logic cmd_ready,
    output dma_tile_pkg::dma_read_cmd_t cmd,
    input logic dma_done, dma_error,
    output logic compute_valid,
    input logic compute_ready,
    output logic [31:0] q_abs_start, kv_abs_start, q_context_start,
    output logic [4:0] q_valid_count,
    output logic [6:0] kv_valid_count,
    output logic first_kv_tile, last_kv_tile,
    input logic compute_done,
    output logic kv_load_bank, kv_compute_bank,
    output logic job_done, job_error
);
    import dma_tile_pkg::*;
    typedef enum logic [3:0] {S_IDLE,S_PREP,S_ADDR_REQ,S_ADDR_WAIT,S_CMD,S_DMA_WAIT,
        S_COMPUTE,S_WAIT_COMPUTE,S_NEXT,S_DONE,S_ERROR,
        S_JOB_CHECK,S_CAUSAL_BOUND,S_CAUSAL_DECIDE} state_t;
    state_t st;
    logic [31:0] qs, ks;
    logic [31:0] qb [0:7];
    logic [2:0] phase;
    logic [37:0] q2_data_addr_wide, q2_scale_addr_wide;
    logic [37:0] qscale_bytes_wide, qscale_round_wide, qscale_padded_wide;
    logic q2_address_overflow;

    logic [34:0] total_contexts_w, tile_context_base_w;
    logic [31:0] total_contexts, q_dma_start;
    logic [4:0] q_context_count;
    cla_adder #(.WIDTH(35)) u_group_total(.A({q_token_count,3'b000}),.B(~{3'b000,q_token_count}),.Cin(1'b1),.Sum(total_contexts_w),.Cout());
    cla_adder #(.WIDTH(35)) u_group_offset(.A({qs,3'b000}),.B(~{3'b000,qs}),.Cin(1'b1),.Sum(tile_context_base_w),.Cout());
    assign total_contexts=GROUPED_GQA ? total_contexts_w[31:0] : q_token_count;
    assign q_dma_start=GROUPED_GQA ? tile_context_base_w[31:0] : qs;
    assign q_context_start=q_dma_start;
    assign qscale_bytes_wide={5'b0,total_contexts,1'b0};

    cla_adder #(.WIDTH(38)) u_qscale_round (
        .A(qscale_bytes_wide), .B(38'd31), .Cin(1'b0),
        .Sum(qscale_round_wide), .Cout()
    );

    assign qscale_padded_wide = {qscale_round_wide[37:5], 5'b0};

    cla_adder #(.WIDTH(38)) u_q2_data_addr (
        .A({6'b0, q_data_base}), .B({1'b0, total_contexts, 5'b0}),
        .Cin(1'b0), .Sum(q2_data_addr_wide), .Cout()
    );

    cla_adder #(.WIDTH(38)) u_q2_scale_addr (
        .A({6'b0, q_scale_base}), .B(qscale_padded_wide),
        .Cin(1'b0), .Sum(q2_scale_addr_wide), .Cout()
    );

    assign q2_address_overflow = (|q2_data_addr_wide[37:32]) ||
                                 (|q2_scale_addr_wide[37:32]) || (GROUPED_GQA && (|total_contexts_w[34:32]));
    logic [31:0] m_reg, n_reg, q_pos_reg, kv_pos_reg;
    logic [31:0] this_base;
    logic [31:0] this_token;
    logic [31:0] address_value;
    logic address_overflow, address_valid, address_ready;
    logic [31:0] req_count;
    logic [31:0] q_remaining, kv_remaining;
    logic [31:0] q_count_full, kv_count_full;
    logic [31:0] q_abs_reg, kv_abs_reg;
    logic first_reg, last_reg;
    logic [32:0] q_end_w, next_k_abs_w, q_end_reg, next_k_abs_reg;
    logic [32:0] q_job_end_w, kv_job_end_w;
    logic position_overflow, current_k_before_q_end, next_k_before_q_end;
    logic empty_reg;

    cla_adder #(.WIDTH(33)) u_q_job_end (
        .A({1'b0,q_pos_reg}), .B({1'b0,m_reg}), .Cin(1'b0),
        .Sum(q_job_end_w), .Cout()
    );
    cla_adder #(.WIDTH(33)) u_kv_job_end (
        .A({1'b0,kv_pos_reg}), .B({1'b0,n_reg}), .Cin(1'b0),
        .Sum(kv_job_end_w), .Cout()
    );
    assign position_overflow = (q_job_end_w[32] && (|q_job_end_w[31:0])) ||
                               (kv_job_end_w[32] && (|kv_job_end_w[31:0]));

    dma_read_cmd_t pending;
    assign job_ready = st == S_IDLE && !abort_i;
    assign cmd_valid = st == S_CMD && !abort_i && !compute_error_i;
    assign cmd = pending;
    assign compute_valid = st == S_COMPUTE && !abort_i && !compute_error_i;
    assign q_abs_start=q_abs_reg;
    assign kv_abs_start=kv_abs_reg;
    assign q_context_count=GROUPED_GQA ? (q_count_full==32'd1 ? 5'd7 : 5'd14) : q_count_full[4:0];
    assign q_valid_count=q_context_count;
    assign kv_valid_count=kv_count_full[6:0];
    assign first_kv_tile=first_reg;
    assign last_kv_tile=last_reg;
    localparam logic [31:0] BR_COUNT = GROUPED_GQA ? 32'd2 : BR;
    localparam logic [31:0] BC_COUNT = BC;
    logic [31:0] qs_next, ks_next, q_abs_next, kv_abs_next;
    logic [2:0] phase_next;
    logic q_rem_lt_br, kv_rem_lt_bc, qs_next_lt_m, ks_next_lt_n;

    cla_adder #(.WIDTH(33)) u_q_tile_end (
        .A({1'b0,q_abs_reg}), .B({1'b0,q_count_full}), .Cin(1'b0),
        .Sum(q_end_w), .Cout()
    );
    cla_adder #(.WIDTH(33)) u_next_k_abs (
        .A({1'b0,kv_abs_reg}), .B({1'b0,BC_COUNT}), .Cin(1'b0),
        .Sum(next_k_abs_w), .Cout()
    );
    comparator #(.WIDTH(33)) u_current_k_before_q_end (
        .i_a({1'b0,kv_abs_reg}), .i_b(q_end_reg), .i_unsigned(1'b1),
        .o_greater(), .o_less(current_k_before_q_end), .o_equal()
    );
    comparator #(.WIDTH(33)) u_next_k_before_q_end (
        .i_a(next_k_abs_reg), .i_b(q_end_reg), .i_unsigned(1'b1),
        .o_greater(), .o_less(next_k_before_q_end), .o_equal()
    );

    cla_adder #(.WIDTH(32)) u_q_remaining (
        .A(m_reg), .B(~qs), .Cin(1'b1), .Sum(q_remaining), .Cout()
    );
    cla_adder #(.WIDTH(32)) u_kv_remaining (
        .A(n_reg), .B(~ks), .Cin(1'b1), .Sum(kv_remaining), .Cout()
    );
    cla_adder #(.WIDTH(32)) u_q_next (
        .A(qs), .B(BR_COUNT), .Cin(1'b0), .Sum(qs_next), .Cout()
    );
    cla_adder #(.WIDTH(32)) u_kv_next (
        .A(ks), .B(BC_COUNT), .Cin(1'b0), .Sum(ks_next), .Cout()
    );
    cla_adder #(.WIDTH(32)) u_q_abs (
        .A(q_pos_reg), .B(qs), .Cin(1'b0), .Sum(q_abs_next), .Cout()
    );
    cla_adder #(.WIDTH(32)) u_kv_abs (
        .A(kv_pos_reg), .B(ks), .Cin(1'b0), .Sum(kv_abs_next), .Cout()
    );
    cla_adder #(.WIDTH(3)) u_phase_inc (
        .A(phase), .B(3'b0), .Cin(1'b1), .Sum(phase_next), .Cout()
    );

    comparator #(.WIDTH(32)) u_q_count_check (
        .i_a(q_remaining), .i_b(BR_COUNT), .i_unsigned(1'b1),
        .o_greater(), .o_less(q_rem_lt_br), .o_equal()
    );
    comparator #(.WIDTH(32)) u_kv_count_check (
        .i_a(kv_remaining), .i_b(BC_COUNT), .i_unsigned(1'b1),
        .o_greater(), .o_less(kv_rem_lt_bc), .o_equal()
    );
    comparator #(.WIDTH(32)) u_q_next_check (
        .i_a(qs_next), .i_b(m_reg), .i_unsigned(1'b1),
        .o_greater(), .o_less(qs_next_lt_m), .o_equal()
    );
    comparator #(.WIDTH(32)) u_kv_next_check (
        .i_a(ks_next), .i_b(n_reg), .i_unsigned(1'b1),
        .o_greater(), .o_less(ks_next_lt_n), .o_equal()
    );

    tensor_sel_t phase_tensor;
    always_comb begin
        case (phase[2:1])
            2'b00: phase_tensor = TENSOR_Q;
            2'b01: phase_tensor = TENSOR_Q2;
            2'b10: phase_tensor = TENSOR_K;
            default: phase_tensor = TENSOR_V;
        endcase
    end
    assign address_ready = st == S_ADDR_REQ;
    always_comb begin
        case(phase)
            0: begin this_base=qb[0]; this_token=q_dma_start; req_count={22'd0,q_context_count,5'b0}; end
            1: begin this_base=qb[1]; this_token=q_dma_start; req_count={26'd0,q_context_count,1'b0}; end
            2: begin this_base=qb[2]; this_token=q_dma_start; req_count={22'd0,q_context_count,5'b0}; end
            3: begin this_base=qb[3]; this_token=q_dma_start; req_count={26'd0,q_context_count,1'b0}; end
            4: begin this_base=qb[4]; this_token=ks; req_count={kv_count_full[26:0], 5'b0}; end
            5: begin this_base=qb[5]; this_token=ks; req_count={kv_count_full[30:0], 1'b0}; end
            6: begin this_base=qb[6]; this_token=ks; req_count={kv_count_full[26:0], 5'b0}; end
            default: begin this_base=qb[7]; this_token=ks; req_count={kv_count_full[30:0], 1'b0}; end
        endcase
    end
    tile_address_generator u_address (
        .clk, .rst_n,
        .req_valid(address_ready), .req_ready(),
        .base_addr(this_base), .token_start(this_token), .is_scale(phase[0]),
        .rsp_valid(address_valid), .rsp_addr(address_value), .rsp_overflow(address_overflow)
    );
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            st<=S_IDLE; qs<=0; ks<=0; phase<=0; m_reg<=0; n_reg<=0;
            q_pos_reg<=0; kv_pos_reg<=0; q_count_full<=0; kv_count_full<=0;
            q_abs_reg<=0; kv_abs_reg<=0; first_reg<=0; last_reg<=0;
            q_end_reg<='0; next_k_abs_reg<='0; empty_reg<=1'b0;
            pending<='0; job_done<=0; job_error<=0;
            kv_load_bank<=0; kv_compute_bank<=0;
            for(integer i=0;i<8;i=i+1) qb[i]<=0;
        end else begin
            job_done<=0; job_error<=0;
            case(st)
                S_IDLE: if(job_valid && !abort_i) begin
                    qb[0]<=q_data_base; qb[1]<=q_scale_base;
                    qb[2]<=q2_data_addr_wide[31:0];
                    qb[3]<=q2_scale_addr_wide[31:0];
                    qb[4]<=k_data_base; qb[5]<=k_scale_base;
                    qb[6]<=v_data_base; qb[7]<=v_scale_base;
                    m_reg<=q_token_count; n_reg<=kv_token_count;
                    q_pos_reg<=q_position_base; kv_pos_reg<=kv_position_base;
                    qs<=0; ks<=0; phase<=0; kv_load_bank<=0; kv_compute_bank<=0;
                    if(q_token_count==0 || kv_token_count==0 || q2_address_overflow) st<=S_ERROR;
                    else if(CAUSAL_MASK_ENABLE) st<=S_JOB_CHECK;
                    else st<=S_PREP;
                end
                S_JOB_CHECK: begin
                    if(position_overflow) st<=S_ERROR;
                    else st<=S_PREP;
                end
                S_PREP: begin
                    q_count_full <= q_rem_lt_br ? q_remaining : BR_COUNT;
                    kv_count_full <= kv_rem_lt_bc ? kv_remaining : BC_COUNT;
                    q_abs_reg <= q_abs_next;
                    kv_abs_reg <= kv_abs_next;
                    first_reg <= ks==0;
                    last_reg <= ~ks_next_lt_n;
                    empty_reg <= 1'b0;
                    if(CAUSAL_MASK_ENABLE) st<=S_CAUSAL_BOUND;
                    else st<=S_ADDR_REQ;
                end
                S_CAUSAL_BOUND: begin
                    q_end_reg <= q_end_w;
                    next_k_abs_reg <= next_k_abs_w;
                    st<=S_CAUSAL_DECIDE;
                end
                S_CAUSAL_DECIDE: begin
                    last_reg <= last_reg || !next_k_before_q_end || !current_k_before_q_end;
                    empty_reg <= !current_k_before_q_end;
                    st<=S_ADDR_REQ;
                end
                S_ADDR_REQ: st<=S_ADDR_WAIT;
                S_ADDR_WAIT: if(address_valid) begin
                    if(address_overflow) st<=S_ERROR;
                    else begin
                        pending.src_addr<=address_value;
                        pending.byte_count<=req_count;
                        pending.tensor_sel<= phase_tensor;
                        pending.data_type<=phase[0] ? SCALE_E8M0 : DATA_FP4;
                        pending.dst_offset<='0;
                        st<=S_CMD;
                    end
                end
                S_CMD: if(cmd_ready) st<=S_DMA_WAIT;
                S_DMA_WAIT: begin
                    if(dma_error) st<=S_ERROR;
                    else if(dma_done) begin
                        if(phase==7 || (CAUSAL_MASK_ENABLE && empty_reg && phase==3))
                            st<=S_COMPUTE;
                        else begin phase<=phase_next; st<=S_ADDR_REQ; end
                    end
                end
                S_COMPUTE: if(compute_ready) begin
                    kv_compute_bank<=kv_load_bank;
                    if(!last_reg) begin
                        kv_load_bank<=~kv_load_bank;
                        ks<=ks_next; phase<=4; st<=S_PREP;
                    end else st<=S_WAIT_COMPUTE;
                end
                S_WAIT_COMPUTE: if(compute_done) st<=S_NEXT;
                S_NEXT: begin
                    if(!last_reg) begin
                        ks<=ks_next; phase<=4; st<=S_PREP;
                    end else if(qs_next_lt_m) begin
                        qs<=qs_next; ks<=0; phase<=0; kv_load_bank<=0; st<=S_PREP;
                    end else st<=S_DONE;
                end
                S_DONE: begin job_done<=1; st<=S_IDLE; end
                S_ERROR: begin job_error<=1; st<=S_IDLE; end
                default: st<=S_IDLE;
            endcase
            if(abort_i) begin
                st<=S_IDLE;
                job_done<=0;
                job_error<=0;
            end else if(compute_error_i && st!=S_IDLE) begin
                st<=S_ERROR;
                job_done<=0;
            end
        end
    end
endmodule

module tile_address_generator (
    input  logic        clk, rst_n,
    input  logic        req_valid,
    output logic        req_ready,
    input  logic [31:0] base_addr,
    input  logic [31:0] token_start,
    input  logic        is_scale,
    output logic        rsp_valid,
    output logic [31:0] rsp_addr,
    output logic        rsp_overflow
);
    logic [37:0] token_offset_wide, address_wide;

    assign token_offset_wide = is_scale ?
        {5'b0, token_start, 1'b0} : {1'b0, token_start, 5'b0};

    cla_adder #(.WIDTH(38)) u_address_add (
        .A({6'b0, base_addr}), .B(token_offset_wide), .Cin(1'b0),
        .Sum(address_wide), .Cout()
    );

    assign req_ready = !rsp_valid;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rsp_valid <= 1'b0;
            rsp_addr <= '0;
            rsp_overflow <= 1'b0;
        end else begin
            rsp_valid <= 1'b0;
            if (req_valid && req_ready) begin
                rsp_addr <= address_wide[31:0];
                rsp_overflow <= |address_wide[37:32];
                rsp_valid <= 1'b1;
            end
        end
    end
endmodule
