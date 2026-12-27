// Final step of a row: O = O_sum x (1/l).
module attention_output_normalize #(
    parameter integer Q_AW        = 4,
    parameter integer D_MODEL_P   = 64,
    parameter integer BF16_W_P    = 16,
    parameter integer VEC_BF16_W  = D_MODEL_P * BF16_W_P,

    parameter integer NORM_LANES  = 4
)(
    input  logic clk,
    input  logic rst_n,

    input  logic                    in_valid,
    output logic                    in_ready,

    input  logic [Q_AW-1:0]         q_idx_in,
    input  logic [VEC_BF16_W-1:0]   o_num_in,
    input  logic [15:0]             l_final_in,

    output logic                    out_valid,
    input  logic                    out_ready,

    output logic [Q_AW-1:0]         q_idx_out,
    output logic [VEC_BF16_W-1:0]   o_final_out
);

    logic input_reg_en, inv_l_reg_en, lane_reg_en;
    logic chunk_write_reg_en, chunk_inc_reg_en;
    logic last_chunk;
    logic recip_in_valid, recip_in_ready, recip_out_valid, recip_out_ready;

    attention_output_normalize_controller u_controller (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_ready(in_ready),
        .out_valid(out_valid), .out_ready(out_ready),
        .recip_in_valid(recip_in_valid), .recip_in_ready(recip_in_ready),
        .recip_out_valid(recip_out_valid), .recip_out_ready(recip_out_ready),
        .last_chunk(last_chunk),
        .input_reg_en(input_reg_en), .inv_l_reg_en(inv_l_reg_en),
        .lane_reg_en(lane_reg_en), .chunk_write_reg_en(chunk_write_reg_en),
        .chunk_inc_reg_en(chunk_inc_reg_en)
    );

    attention_output_normalize_datapath #(
        .Q_AW(Q_AW), .D_MODEL_P(D_MODEL_P), .BF16_W_P(BF16_W_P),
        .VEC_BF16_W(VEC_BF16_W), .NORM_LANES(NORM_LANES)
    ) u_datapath (
        .clk(clk), .rst_n(rst_n),
        .q_idx_in(q_idx_in), .o_num_in(o_num_in), .l_final_in(l_final_in),
        .q_idx_out(q_idx_out), .o_final_out(o_final_out),
        .recip_in_valid(recip_in_valid), .recip_in_ready(recip_in_ready),
        .recip_out_valid(recip_out_valid), .recip_out_ready(recip_out_ready),
        .last_chunk(last_chunk),
        .input_reg_en(input_reg_en), .inv_l_reg_en(inv_l_reg_en),
        .lane_reg_en(lane_reg_en), .chunk_write_reg_en(chunk_write_reg_en),
        .chunk_inc_reg_en(chunk_inc_reg_en)
    );
endmodule

module attention_output_normalize_controller (
    input  logic clk, rst_n,
    input  logic in_valid, out_ready,
    output logic in_ready, out_valid,
    input  logic recip_in_ready, recip_out_valid, last_chunk,
    output logic recip_in_valid, recip_out_ready,
    output logic input_reg_en, inv_l_reg_en, lane_reg_en,
    output logic chunk_write_reg_en, chunk_inc_reg_en
);
    typedef enum logic [2:0] {
        S_IDLE,
        S_RECIP_REQ,
        S_RECIP_WAIT,
        S_MUL_CHUNK,
        S_WRITE_CHUNK,
        S_EMIT
    } state_t;

    state_t cur_state;
    state_t next_state;

    logic fire_in;
    logic fire_out;

    assign in_ready  = (cur_state == S_IDLE);
    assign fire_in   = in_valid && in_ready;

    assign out_valid = (cur_state == S_EMIT);
    assign fire_out  = out_valid && out_ready;

    logic recip_fire_in;
    logic recip_fire_out;

    assign recip_in_valid =
        (cur_state == S_RECIP_REQ);

    assign recip_out_ready =
        (cur_state == S_RECIP_WAIT);

    assign recip_fire_in =
        recip_in_valid &&
        recip_in_ready;

    assign recip_fire_out =
        recip_out_valid &&
        recip_out_ready;

    assign input_reg_en       = fire_in;
    assign inv_l_reg_en       = recip_fire_out;
    assign lane_reg_en        = (cur_state == S_MUL_CHUNK);
    assign chunk_write_reg_en = (cur_state == S_WRITE_CHUNK);
    assign chunk_inc_reg_en   = chunk_write_reg_en && !last_chunk;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cur_state <= S_IDLE;
        end else begin
            cur_state <= next_state;
        end
    end

    always_comb begin
        next_state = cur_state;

        unique case (cur_state)

            S_IDLE: begin
                if (fire_in) begin
                    next_state = S_RECIP_REQ;
                end
            end

            S_RECIP_REQ: begin
                if (recip_fire_in) begin
                    next_state = S_RECIP_WAIT;
                end
            end

            S_RECIP_WAIT: begin
                if (recip_fire_out) begin
                    next_state = S_MUL_CHUNK;
                end
            end

            S_MUL_CHUNK: begin
                next_state = S_WRITE_CHUNK;
            end

            S_WRITE_CHUNK: begin
                if (last_chunk) begin
                    next_state = S_EMIT;
                end else begin
                    next_state = S_MUL_CHUNK;
                end
            end

            S_EMIT: begin
                if (fire_out) begin
                    next_state = S_IDLE;
                end
            end

            default: begin
                next_state = S_IDLE;
            end

        endcase
    end
endmodule

module attention_output_normalize_datapath #(
    parameter integer Q_AW       = 4,
    parameter integer D_MODEL_P  = 64,
    parameter integer BF16_W_P   = 16,
    parameter integer VEC_BF16_W = D_MODEL_P * BF16_W_P,
    parameter integer NORM_LANES = 4
)(
    input  logic clk, rst_n,
    input  logic [Q_AW-1:0] q_idx_in,
    input  logic [VEC_BF16_W-1:0] o_num_in,
    input  logic [15:0] l_final_in,
    output logic [Q_AW-1:0] q_idx_out,
    output logic [VEC_BF16_W-1:0] o_final_out,
    input  logic recip_in_valid, recip_out_ready,
    output logic recip_in_ready, recip_out_valid, last_chunk,
    input  logic input_reg_en, inv_l_reg_en, lane_reg_en,
    input  logic chunk_write_reg_en, chunk_inc_reg_en
);
    localparam logic [15:0] BF16_ONE = 16'h3F80;

    localparam integer NUM_CHUNKS =
        D_MODEL_P / NORM_LANES;

    localparam integer CHUNK_AW =
        (NUM_CHUNKS <= 1) ? 1 : $clog2(NUM_CHUNKS);

    localparam integer ELEM_AW =
        (D_MODEL_P <= 1) ? 1 : $clog2(D_MODEL_P);

    localparam integer BIT_AW =
        (VEC_BF16_W <= 1) ? 1 : $clog2(VEC_BF16_W);

    logic [Q_AW-1:0]       q_idx_reg;
    logic [VEC_BF16_W-1:0] o_num_reg;
    logic [VEC_BF16_W-1:0] o_final_reg;
    logic [15:0]           l_final_reg;
    logic [15:0]           inv_l_reg;

    assign q_idx_out   = q_idx_reg;
    assign o_final_out = o_final_reg;

    logic [CHUNK_AW-1:0] chunk_idx;
    logic [CHUNK_AW-1:0] chunk_idx_next;

    cla_adder #(.WIDTH(CHUNK_AW)) u_chunk_increment (
        .A   (chunk_idx),
        .B   ({CHUNK_AW{1'b0}}),
        .Cin (1'b1),
        .Sum (chunk_idx_next),
        .Cout()
    );

    assign last_chunk =
        (chunk_idx == (NUM_CHUNKS - 1));

    logic [15:0] recip_out;

    bf16_reciprocal_nr u_bf16_reciprocal_nr (
        .clk        (clk),
        .rst_n      (rst_n),

        .in_valid   (recip_in_valid),
        .in_ready   (recip_in_ready),
        .divisor    (l_final_reg),

        .out_valid  (recip_out_valid),
        .out_ready  (recip_out_ready),
        .reciprocal (recip_out)
    );

    logic [ELEM_AW-1:0] elem_idx_w [0:NORM_LANES-1];
    logic [BIT_AW-1:0]  bit_base_w [0:NORM_LANES-1];

    logic [15:0] o_num_lane_w   [0:NORM_LANES-1];
    logic [15:0] o_num_lane_r   [0:NORM_LANES-1];
    logic [15:0] o_final_lane_w [0:NORM_LANES-1];

    logic [ELEM_AW-1:0] generic_chunk_base;
    genvar bit_idx;
    generate
        if ((NORM_LANES != 4) && (NORM_LANES != 8)) begin : GEN_GENERIC_BASE
            logic [ELEM_AW-1:0] partial_sum [0:CHUNK_AW];
            assign partial_sum[0] = '0;

            for (bit_idx = 0; bit_idx < CHUNK_AW; bit_idx = bit_idx + 1) begin : GEN_PARTIAL
                localparam logic [ELEM_AW-1:0] PARTIAL_CONST =
                    NORM_LANES * (2 ** bit_idx);
                logic [ELEM_AW-1:0] partial_value;
                assign partial_value = chunk_idx[bit_idx] ? PARTIAL_CONST : '0;

                cla_adder #(.WIDTH(ELEM_AW)) u_partial_add (
                    .A   (partial_sum[bit_idx]),
                    .B   (partial_value),
                    .Cin (1'b0),
                    .Sum (partial_sum[bit_idx+1]),
                    .Cout()
                );
            end
            assign generic_chunk_base = partial_sum[CHUNK_AW];
        end else begin : GEN_NO_GENERIC_BASE
            assign generic_chunk_base = '0;
        end
    endgenerate

    genvar lane;
    generate
        for (lane = 0; lane < NORM_LANES; lane = lane + 1) begin
            : GEN_NORM_LANE

            if (NORM_LANES == 4) begin : GEN_IDX_4

                localparam logic [1:0] LANE_IDX = lane;

                assign elem_idx_w[lane] =
                    {chunk_idx, LANE_IDX};

            end else if (NORM_LANES == 8) begin : GEN_IDX_8

                localparam logic [2:0] LANE_IDX = lane;

                assign elem_idx_w[lane] =
                    {chunk_idx, LANE_IDX};

            end else begin : GEN_IDX_GENERIC

                localparam logic [ELEM_AW-1:0] LANE_IDX = lane;

                cla_adder #(.WIDTH(ELEM_AW)) u_lane_index (
                    .A   (generic_chunk_base),
                    .B   (LANE_IDX),
                    .Cin (1'b0),
                    .Sum (elem_idx_w[lane]),
                    .Cout()
                );

            end

            assign bit_base_w[lane] =
                {elem_idx_w[lane], 4'b0000};

            assign o_num_lane_w[lane] =
                o_num_reg[
                    bit_base_w[lane] +: BF16_W_P
                ];

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    o_num_lane_r[lane] <= '0;
                end else if (lane_reg_en) begin
                    o_num_lane_r[lane] <= o_num_lane_w[lane];
                end
            end

            bf16_mul u_bf16_mul_o_final (
                .a (o_num_lane_r[lane]),
                .b (inv_l_reg),
                .y (o_final_lane_w[lane])
            );

        end
    endgenerate

    integer i;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            q_idx_reg   <= '0;
            o_num_reg   <= '0;
            o_final_reg <= '0;

            l_final_reg <= BF16_ONE;
            inv_l_reg   <= BF16_ONE;

            chunk_idx   <= '0;
        end else begin

            if (input_reg_en) begin
                q_idx_reg   <= q_idx_in;
                o_num_reg   <= o_num_in;
                l_final_reg <= l_final_in;

                o_final_reg <= '0;
                chunk_idx   <= '0;
            end

            if (inv_l_reg_en) begin
                inv_l_reg <= recip_out;
            end

            if (chunk_write_reg_en) begin

                for (i = 0; i < NORM_LANES; i = i + 1) begin
                    o_final_reg[
                        bit_base_w[i] +: BF16_W_P
                    ] <= o_final_lane_w[i];
                end

            end

            if (chunk_inc_reg_en) begin
                chunk_idx <= chunk_idx_next;
            end
        end
    end

endmodule

// BF16 reciprocal 1/l by Newton-Raphson.
module bf16_reciprocal_nr (
    input  logic        clk,
    input  logic        rst_n,

    input  logic        in_valid,
    output logic        in_ready,
    input  logic [15:0] divisor,

    output logic        out_valid,
    input  logic        out_ready,
    output logic [15:0] reciprocal
);

    logic input_reg_en, tmp_reg_en, dx_reg_en, term_reg_en;
    logic x_reg_en, x_mul_sel, sub_reg_en;
    logic iter_reg_en, iter_clear;
    logic reciprocal_reg_en, reciprocal_rescale_sel;
    logic [1:0] mul_sel, sub_sel;
    logic special_exp, iter_last;

    bf16_reciprocal_controller u_controller (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_ready(in_ready),
        .out_valid(out_valid), .out_ready(out_ready),
        .special_exp(special_exp), .iter_last(iter_last),
        .input_reg_en(input_reg_en), .tmp_reg_en(tmp_reg_en),
        .dx_reg_en(dx_reg_en), .term_reg_en(term_reg_en),
        .x_reg_en(x_reg_en), .x_mul_sel(x_mul_sel), .sub_reg_en(sub_reg_en),
        .iter_reg_en(iter_reg_en), .iter_clear(iter_clear),
        .reciprocal_reg_en(reciprocal_reg_en),
        .reciprocal_rescale_sel(reciprocal_rescale_sel),
        .mul_sel(mul_sel), .sub_sel(sub_sel)
    );

    bf16_reciprocal_datapath u_datapath (
        .clk(clk), .rst_n(rst_n),
        .divisor(divisor), .reciprocal(reciprocal),
        .special_exp(special_exp), .iter_last(iter_last),
        .input_reg_en(input_reg_en), .tmp_reg_en(tmp_reg_en),
        .dx_reg_en(dx_reg_en), .term_reg_en(term_reg_en),
        .x_reg_en(x_reg_en), .x_mul_sel(x_mul_sel), .sub_reg_en(sub_reg_en),
        .iter_reg_en(iter_reg_en), .iter_clear(iter_clear),
        .reciprocal_reg_en(reciprocal_reg_en),
        .reciprocal_rescale_sel(reciprocal_rescale_sel),
        .mul_sel(mul_sel), .sub_sel(sub_sel)
    );
endmodule

module bf16_reciprocal_controller (
    input  logic clk, rst_n,
    input  logic in_valid, out_ready,
    output logic in_ready, out_valid,
    input  logic special_exp, iter_last,
    output logic input_reg_en, tmp_reg_en, dx_reg_en, term_reg_en,
    output logic x_reg_en, x_mul_sel, sub_reg_en,
    output logic iter_reg_en, iter_clear,
    output logic reciprocal_reg_en, reciprocal_rescale_sel,
    output logic [1:0] mul_sel, sub_sel
);
    typedef enum logic [3:0] {
        S_IDLE,
        S_PREP,

        S_X0_MUL,
        S_X0_SUB_CAPTURE,
        S_X0_SUB,

        S_NR_DX,
        S_NR_SUB_CAPTURE,
        S_NR_SUB,
        S_NR_X,

        S_RESCALE,
        S_EMIT
    } state_t;

    state_t cur_state;
    state_t next_state;

    logic fire_in;
    logic fire_out;

    assign in_ready  = (cur_state == S_IDLE);
    assign fire_in   = in_valid && in_ready;

    assign out_valid = (cur_state == S_EMIT);
    assign fire_out  = out_valid && out_ready;

    always_comb begin
        mul_sel = 2'd0;
        sub_sel = 2'd0;
        unique case (cur_state)
            S_X0_MUL:         mul_sel = 2'd1;
            S_NR_DX:          mul_sel = 2'd2;
            S_NR_X:           mul_sel = 2'd3;
            S_X0_SUB_CAPTURE: sub_sel = 2'd1;
            S_NR_SUB_CAPTURE: sub_sel = 2'd2;
            default: begin end
        endcase
    end

    assign input_reg_en = fire_in;
    assign tmp_reg_en = (cur_state == S_X0_MUL);
    assign dx_reg_en = (cur_state == S_NR_DX);
    assign term_reg_en = (cur_state == S_NR_SUB);
    assign sub_reg_en = (cur_state == S_X0_SUB_CAPTURE) ||
                        (cur_state == S_NR_SUB_CAPTURE);
    assign x_reg_en = (cur_state == S_X0_SUB) || (cur_state == S_NR_X);
    assign x_mul_sel = (cur_state == S_NR_X);

    assign iter_clear = fire_in || (cur_state == S_X0_SUB);
    assign iter_reg_en = iter_clear || ((cur_state == S_NR_X) && !iter_last);

    assign reciprocal_reg_en = ((cur_state == S_PREP) && special_exp) ||
                               (cur_state == S_RESCALE);
    assign reciprocal_rescale_sel = (cur_state == S_RESCALE);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cur_state <= S_IDLE;
        end else begin
            cur_state <= next_state;
        end
    end

    always_comb begin
        next_state = cur_state;

        unique case (cur_state)

            S_IDLE: begin
                if (fire_in) begin
                    next_state = S_PREP;
                end
            end

            S_PREP: begin
                if (special_exp) begin
                    next_state = S_EMIT;
                end else begin
                    next_state = S_X0_MUL;
                end
            end

            S_X0_MUL: begin
                next_state = S_X0_SUB_CAPTURE;
            end

            S_X0_SUB_CAPTURE: begin
                next_state = S_X0_SUB;
            end

            S_X0_SUB: begin
                next_state = S_NR_DX;
            end

            S_NR_DX: begin
                next_state = S_NR_SUB_CAPTURE;
            end

            S_NR_SUB_CAPTURE: begin
                next_state = S_NR_SUB;
            end

            S_NR_SUB: begin
                next_state = S_NR_X;
            end

            S_NR_X: begin
                if (iter_last) begin
                    next_state = S_RESCALE;
                end else begin
                    next_state = S_NR_DX;
                end
            end

            S_RESCALE: begin
                next_state = S_EMIT;
            end

            S_EMIT: begin
                if (fire_out) begin
                    next_state = S_IDLE;
                end
            end

            default: begin
                next_state = S_IDLE;
            end

        endcase
    end
endmodule

module bf16_reciprocal_datapath (
    input  logic clk, rst_n,
    input  logic [15:0] divisor,
    output logic [15:0] reciprocal,
    output logic special_exp, iter_last,
    input  logic input_reg_en, tmp_reg_en, dx_reg_en, term_reg_en,
    input  logic x_reg_en, x_mul_sel, sub_reg_en,
    input  logic iter_reg_en, iter_clear,
    input  logic reciprocal_reg_en, reciprocal_rescale_sel,
    input  logic [1:0] mul_sel, sub_sel
);
    localparam logic [15:0] BF16_ZERO      = 16'h0000;
    localparam logic [15:0] BF16_INF       = 16'h7F80;
    localparam logic [15:0] BF16_TWO       = 16'h4000;
    localparam logic [15:0] BF16_48_DIV_17 = 16'h4035;
    localparam logic [15:0] BF16_32_DIV_17 = 16'h3FF1;

    logic        sign_reg;
    logic [7:0]  orig_exp_reg;
    logic [6:0]  orig_frac_reg;

    logic [15:0] d_reg;
    logic [15:0] x_reg;
    logic [15:0] dx_reg;
    logic [15:0] term_reg;
    logic [15:0] tmp_reg;

    logic [1:0]  iter_cnt;
    logic [1:0]  iter_cnt_next;

    assign iter_cnt_next = {iter_cnt[1] ^ iter_cnt[0], ~iter_cnt[0]};

    logic [15:0] reciprocal_reg;
    assign reciprocal = reciprocal_reg;

    logic [15:0] mul_a;
    logic [15:0] mul_b;
    logic [15:0] mul_y;

    logic [15:0] sub_a;
    logic [15:0] sub_b;
    logic [15:0] sub_y;

    bf16_mul u_mul (
        .a (mul_a),
        .b (mul_b),
        .y (mul_y)
    );

    assign special_exp = (orig_exp_reg == 8'd0) || (orig_exp_reg == 8'hFF);
    assign iter_last = (iter_cnt == 2'd1);

    bf16_add_sub u_sub (
        .clk(clk), .rst_n(rst_n), .capture_i(sub_reg_en),
        .A(sub_a), .B(sub_b), .S(1'b1), .result(sub_y)
    );

    always_comb begin
        mul_a = 16'h0000;
        mul_b = 16'h0000;
        unique case (mul_sel)
            2'd1: begin mul_a = BF16_32_DIV_17; mul_b = d_reg; end
            2'd2: begin mul_a = d_reg; mul_b = x_reg; end
            2'd3: begin mul_a = x_reg; mul_b = term_reg; end
            default: begin end
        endcase
    end

    always_comb begin
        sub_a = 16'h0000;
        sub_b = 16'h0000;
        unique case (sub_sel)
            2'd1: begin sub_a = BF16_48_DIV_17; sub_b = tmp_reg; end
            2'd2: begin sub_a = BF16_TWO; sub_b = dx_reg; end
            default: begin end
        endcase
    end

    logic [15:0] rescaled_reciprocal;

    bf16_reciprocal_rescale u_rescale (
        .sign_in     (sign_reg),
        .x_in        (x_reg),
        .orig_exp_in (orig_exp_reg),
        .result_o    (rescaled_reciprocal)
    );

    logic [15:0] special_reciprocal;
    always_comb begin
        special_reciprocal = {sign_reg, 8'd0, 7'd0};
        if ((orig_exp_reg == 8'd0) && (orig_frac_reg == 7'd0)) begin
            special_reciprocal = {sign_reg, 8'hFF, 7'd0};
        end else if (orig_exp_reg == 8'd0) begin
            special_reciprocal = {sign_reg, 8'hFF, 7'd0};
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sign_reg       <= 1'b0;
            orig_exp_reg   <= 8'd0;
            orig_frac_reg  <= 7'd0;

            d_reg          <= 16'h0000;
            x_reg          <= 16'h0000;
            dx_reg         <= 16'h0000;
            term_reg       <= 16'h0000;
            tmp_reg        <= 16'h0000;

            iter_cnt       <= 2'd0;
            reciprocal_reg <= 16'h0000;
        end else begin
            if (input_reg_en) begin
                sign_reg      <= divisor[15];
                orig_exp_reg  <= divisor[14:7];
                orig_frac_reg <= divisor[6:0];
                d_reg         <= {1'b0, 8'd126, divisor[6:0]};
            end
            if (tmp_reg_en)  tmp_reg  <= mul_y;
            if (dx_reg_en)   dx_reg   <= mul_y;
            if (term_reg_en) term_reg <= sub_y;
            if (x_reg_en)    x_reg    <= x_mul_sel ? mul_y : sub_y;
            if (iter_reg_en) iter_cnt <= iter_clear ? 2'd0 : iter_cnt_next;
            if (reciprocal_reg_en)
                reciprocal_reg <= reciprocal_rescale_sel ? rescaled_reciprocal : special_reciprocal;
        end
    end
endmodule

module bf16_reciprocal_rescale (
    input  logic        sign_in,
    input  logic [15:0] x_in,
    input  logic [7:0]  orig_exp_in,
    output logic [15:0] result_o
);

    logic [7:0] x_exp;
    logic [6:0] x_frac;

    logic [9:0] exp_add;
    logic [9:0] exp_new;

    logic exp_underflow;
    logic exp_overflow;

    logic x_exp_zero;
    logic x_exp_inf;

    logic force_zero;
    logic force_inf;

    logic [14:0] result_pre;
    logic [14:0] result_mag;

    assign x_exp  = x_in[14:7];
    assign x_frac = x_in[6:0];

    cla_adder #(.WIDTH(10)) u_exp_add (
        .A   ({2'b00, x_exp}),
        .B   (10'd126),
        .Cin (1'b0),
        .Sum (exp_add),
        .Cout()
    );

    cla_adder #(.WIDTH(10)) u_exp_sub (
        .A   (exp_add),
        .B   (~{2'b00, orig_exp_in}),
        .Cin (1'b1),
        .Sum (exp_new),
        .Cout()
    );

    assign exp_underflow =
        exp_new[9] | (~|exp_new);

    assign exp_overflow =
        ~exp_new[9] &
        (exp_new[8] | (&exp_new[7:0]));

    assign x_exp_zero = ~|x_exp;
    assign x_exp_inf  = &x_exp;

    assign force_zero =
        x_exp_zero |
        (~x_exp_inf & exp_underflow);

    assign force_inf =
        x_exp_inf | exp_overflow;

    assign result_pre = force_inf ?
                        {8'hFF, 7'd0} :
                        {exp_new[7:0], x_frac};

    assign result_mag = force_zero ?
                        15'd0 :
                        result_pre;

    assign result_o = {sign_in, result_mag};

endmodule
