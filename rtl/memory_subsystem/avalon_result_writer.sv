// Avalon-MM write master. Writes each 1024-bit result row to DDR3 as four 256-bit words.
module avalon_result_writer #(
    parameter int unsigned WAIT_TIMEOUT_CYCLES = 0
) (
    input  logic          clk,
    input  logic          rst_n,

    input  logic          start_i,
    input  logic          abort_i,
    input  logic [31:0]   o_base_i,
    input  logic [31:0]   o_capacity_bytes_i,
    input  logic [31:0]   o_token_stride_bytes_i,
    input  logic [31:0]   o_expected_count_i,

    input  logic          result_valid_i,
    output logic          result_ready_o,
    input  logic [31:0]   result_q_idx_i,
    input  logic [1023:0] result_bf16_i,

    output logic [31:0]   avm_address_o,
    output logic          avm_write_o,
    output logic [255:0]  avm_writedata_o,
    output logic [31:0]   avm_byteenable_o,
    output logic          avm_burstcount_o,
    input  logic          avm_waitrequest_i,

    output logic          writer_busy_o,
    output logic          writer_done_o,
    output logic          writer_error_o,
    output logic [31:0]   writer_error_addr_o,
    output logic [31:0]   writer_result_count_o
);
    localparam logic [63:0] VECTOR_BYTES = 64'd128;

    typedef enum logic [2:0] {
        ST_IDLE, ST_WAIT_RESULT, ST_MUL, ST_ADDRESS, ST_CHECK, ST_WRITE, ST_COMPLETE, ST_ERROR
    } state_t;
    state_t state;

    logic [31:0] base_reg, capacity_reg, stride_reg, expected_reg;
    logic [31:0] vector_addr_reg;
    logic [31:0] result_idx_reg;
    logic [63:0] offset_reg, address_reg;
    logic        offset_range_ok_reg;
    logic [1023:0] vector_reg;
    logic [1:0] beat_idx;
    logic [31:0] wait_cycles;
    logic write_timeout_latched;

    logic config_invalid;
    logic [32:0] config_end;
    logic [63:0] offset_next, address_next;
    logic [63:0] offset_end, address_end;
    logic offset_end_gt_capacity, offset_range_ok;
    logic address_end_gt_limit;
    logic [31:0] result_count_next, wait_cycles_next;
    logic [1:0] beat_idx_next;
    logic [9:0] beat_bit_base;
    logic wait_lt_timeout;

    cla_adder #(.WIDTH(33)) u_config_end (
        .A({1'b0, o_base_i}), .B({1'b0, o_capacity_bytes_i}),
        .Cin(1'b0), .Sum(config_end), .Cout()
    );

    assign config_invalid =
        (~|o_expected_count_i) ||
        (~|o_capacity_bytes_i[31:7]) ||
        (~|o_token_stride_bytes_i[31:7]) ||
        (|o_token_stride_bytes_i[4:0]) ||
        (|o_base_i[4:0]) ||
        (config_end[32] && (|config_end[31:0]));

    writer_stride_mul u_stride_mul (
        .idx_i(result_idx_reg), .stride_words_i(stride_reg[31:5]),
        .offset_o(offset_next)
    );

    cla_adder #(.WIDTH(64)) u_vector_address (
        .A({32'd0, base_reg}), .B(offset_reg), .Cin(1'b0),
        .Sum(address_next), .Cout()
    );

    cla_adder #(.WIDTH(64)) u_offset_end (
        .A(offset_reg), .B(VECTOR_BYTES), .Cin(1'b0),
        .Sum(offset_end), .Cout()
    );

    comparator #(.WIDTH(32)) u_capacity_check (
        .i_a(offset_end[31:0]), .i_b(capacity_reg), .i_unsigned(1'b1),
        .o_greater(offset_end_gt_capacity), .o_less(), .o_equal()
    );
    assign offset_range_ok = (~|offset_end[63:32]) && !offset_end_gt_capacity;

    cla_adder #(.WIDTH(64)) u_address_end (
        .A(address_reg), .B(VECTOR_BYTES), .Cin(1'b0),
        .Sum(address_end), .Cout()
    );
    assign address_end_gt_limit = (|address_end[63:33]) ||
                                  (address_end[32] && (|address_end[31:0]));

    cla_adder #(.WIDTH(32)) u_beat_address (
        .A(vector_addr_reg), .B({25'd0, beat_idx, 5'b0}),
        .Cin(1'b0), .Sum(avm_address_o), .Cout()
    );
    assign beat_bit_base = {beat_idx, 8'b0};
    assign beat_idx_next = {beat_idx[1] ^ beat_idx[0], ~beat_idx[0]};

    cla_adder #(.WIDTH(32)) u_result_count (
        .A(writer_result_count_o), .B(32'd0), .Cin(1'b1),
        .Sum(result_count_next), .Cout()
    );

    generate
        if (WAIT_TIMEOUT_CYCLES != 0) begin : GEN_TIMEOUT
            localparam logic [31:0] TIMEOUT_LAST = WAIT_TIMEOUT_CYCLES - 1;
            comparator #(.WIDTH(32)) u_timeout_check (
                .i_a(wait_cycles), .i_b(TIMEOUT_LAST), .i_unsigned(1'b1),
                .o_greater(), .o_less(wait_lt_timeout), .o_equal()
            );
            cla_adder #(.WIDTH(32)) u_wait_count (
                .A(wait_cycles), .B(32'd0), .Cin(1'b1),
                .Sum(wait_cycles_next), .Cout()
            );
        end else begin : GEN_NO_TIMEOUT
            assign wait_lt_timeout = 1'b0;
            assign wait_cycles_next = 32'd0;
        end
    endgenerate

    assign result_ready_o    = (state == ST_WAIT_RESULT) && !abort_i;
    assign writer_busy_o     = (state == ST_WAIT_RESULT) ||
                               (state == ST_MUL) || (state == ST_ADDRESS) ||
                               (state == ST_CHECK) || (state == ST_WRITE);

    assign avm_write_o       = (state == ST_WRITE);
    assign avm_writedata_o   = vector_reg[beat_bit_base +: 256];
    assign avm_byteenable_o  = 32'hFFFF_FFFF;
    assign avm_burstcount_o  = 1'b1;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state                 <= ST_IDLE;
            base_reg              <= '0;
            capacity_reg          <= '0;
            stride_reg            <= '0;
            expected_reg          <= '0;
            vector_addr_reg       <= '0;
            result_idx_reg        <= '0;
            offset_reg            <= '0;
            address_reg           <= '0;
            offset_range_ok_reg   <= 1'b0;
            vector_reg            <= '0;
            beat_idx              <= '0;
            wait_cycles           <= '0;
            write_timeout_latched <= 1'b0;
            writer_done_o         <= 1'b0;
            writer_error_o        <= 1'b0;
            writer_error_addr_o   <= '0;
            writer_result_count_o <= '0;
        end else begin
            writer_done_o  <= 1'b0;
            writer_error_o <= 1'b0;

            case (state)
                ST_IDLE: begin
                    wait_cycles <= '0;
                    if (start_i && !abort_i) begin
                        base_reg              <= o_base_i;
                        capacity_reg          <= o_capacity_bytes_i;
                        stride_reg            <= o_token_stride_bytes_i;
                        expected_reg          <= o_expected_count_i;
                        writer_result_count_o <= '0;
                        writer_error_addr_o   <= '0;
                        write_timeout_latched <= 1'b0;
                        if (config_invalid) begin
                            writer_error_o      <= 1'b1;
                            writer_error_addr_o <= o_base_i;
                            state               <= ST_ERROR;
                        end else begin
                            state <= ST_WAIT_RESULT;
                        end
                    end
                end

                ST_WAIT_RESULT: begin
                    if (result_valid_i && result_ready_o) begin
                        vector_reg     <= result_bf16_i;
                        result_idx_reg <= result_q_idx_i;
                        state          <= ST_MUL;
                    end
                end

                ST_MUL: begin
                    offset_reg <= offset_next;
                    state      <= ST_ADDRESS;
                end

                ST_ADDRESS: begin
                    address_reg <= address_next;
                    offset_range_ok_reg <=
                        offset_range_ok;
                    state <= ST_CHECK;
                end

                ST_CHECK: begin
                    if (!offset_range_ok_reg ||
                        address_end_gt_limit ||
                        (address_reg[4:0] != 5'b0)) begin
                        writer_error_o      <= 1'b1;
                        writer_error_addr_o <= address_reg[31:0];
                        state               <= ST_ERROR;
                    end else begin
                        vector_addr_reg <= address_reg[31:0];
                        beat_idx        <= 2'd0;
                        wait_cycles     <= '0;
                        state           <= ST_WRITE;
                    end
                end

                ST_WRITE: begin
                    if (!avm_waitrequest_i) begin
                        wait_cycles <= '0;
                        if (write_timeout_latched) begin
                            state <= ST_ERROR;
                        end else if (beat_idx == 2'd3) begin
                            writer_result_count_o <= result_count_next;
                            if (result_count_next == expected_reg) begin
                                writer_done_o <= 1'b1;
                                state         <= ST_COMPLETE;
                            end else begin
                                state <= ST_WAIT_RESULT;
                            end
                        end else begin
                            beat_idx <= beat_idx_next;
                        end
                    end else if (WAIT_TIMEOUT_CYCLES != 0 && !abort_i && !write_timeout_latched) begin
                        if (!wait_lt_timeout) begin
                            writer_error_o      <= 1'b1;
                            writer_error_addr_o <= avm_address_o;
                            write_timeout_latched <= 1'b1;
                        end else begin
                            wait_cycles <= wait_cycles_next;
                        end
                    end
                end

                ST_COMPLETE: state <= ST_IDLE;
                ST_ERROR:    state <= ST_IDLE;
                default: state <= ST_IDLE;
            endcase
            if (abort_i) begin
                writer_done_o<=0;
                if (state!=ST_WRITE || !avm_waitrequest_i) state<=ST_IDLE;
            end
        end
    end
endmodule

module writer_stride_mul (
    input  logic [31:0] idx_i,
    input  logic [26:0] stride_words_i,
    output logic [63:0] offset_o
);
    localparam integer W = 59;
    logic [27*W-1:0] pp;
    logic [18*W-1:0] rows1;
    logic [12*W-1:0] rows2;
    logic [8*W-1:0]  rows3;
    logic [6*W-1:0]  rows4;
    logic [4*W-1:0]  rows5;
    logic [3*W-1:0]  rows6;
    logic [2*W-1:0]  rows7;
    logic [W-1:0] product_words;

    genvar g;
    generate
        for (g = 0; g < 27; g = g + 1) begin : GEN_PP
            assign pp[g*W +: W] =
                {{(27-g){1'b0}}, (idx_i & {32{stride_words_i[g]}}), {g{1'b0}}};
        end
    endgenerate

    writer_csa_reduce #(.W(W), .N_IN(27)) u_l1 (.rows_i(pp),    .rows_o(rows1));
    writer_csa_reduce #(.W(W), .N_IN(18)) u_l2 (.rows_i(rows1), .rows_o(rows2));
    writer_csa_reduce #(.W(W), .N_IN(12)) u_l3 (.rows_i(rows2), .rows_o(rows3));
    writer_csa_reduce #(.W(W), .N_IN(8))  u_l4 (.rows_i(rows3), .rows_o(rows4));
    writer_csa_reduce #(.W(W), .N_IN(6))  u_l5 (.rows_i(rows4), .rows_o(rows5));
    writer_csa_reduce #(.W(W), .N_IN(4))  u_l6 (.rows_i(rows5), .rows_o(rows6));
    writer_csa_reduce #(.W(W), .N_IN(3))  u_l7 (.rows_i(rows6), .rows_o(rows7));

    cla_adder #(.WIDTH(W)) u_product_add (
        .A(rows7[0 +: W]), .B(rows7[W +: W]), .Cin(1'b0),
        .Sum(product_words), .Cout()
    );
    assign offset_o = {product_words, 5'b0};
endmodule

module writer_csa_reduce #(
    parameter integer W = 59,
    parameter integer N_IN = 3,
    parameter integer N_OUT = 2*(N_IN/3) + N_IN%3
)(
    input  logic [N_IN*W-1:0] rows_i,
    output logic [N_OUT*W-1:0] rows_o
);
    localparam integer GROUPS = N_IN/3;
    localparam integer REM = N_IN%3;
    genvar g, r;
    generate
        for (g = 0; g < GROUPS; g = g + 1) begin : GEN_COMPRESS
            logic [W-1:0] a, b, c, carry_bits;
            assign a = rows_i[(3*g)*W +: W];
            assign b = rows_i[(3*g+1)*W +: W];
            assign c = rows_i[(3*g+2)*W +: W];
            assign rows_o[(2*g)*W +: W] = a ^ b ^ c;
            assign carry_bits = (a & b) | (a & c) | (b & c);
            assign rows_o[(2*g+1)*W +: W] = {carry_bits[W-2:0], 1'b0};
        end
        for (r = 0; r < REM; r = r + 1) begin : GEN_REMAINDER
            assign rows_o[(2*GROUPS+r)*W +: W] = rows_i[(3*GROUPS+r)*W +: W];
        end
    endgenerate
endmodule
