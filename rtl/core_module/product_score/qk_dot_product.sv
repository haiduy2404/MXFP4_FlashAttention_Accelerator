// Dot product of 64 Q and K elements (two MXFP4 blocks of 32).
// Each block is summed by a Wallace tree, then the two sums are aligned by scale and added.
module qk_dot_product (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         start,
    input  logic [127:0] q1,
    input  logic [127:0] k1,
    input  logic [127:0] q2,
    input  logic [127:0] k2,
    input  logic [7:0]   scale_q1,
    input  logic [7:0]   scale_k1,
    input  logic [7:0]   scale_q2,
    input  logic [7:0]   scale_k2,
    output logic [9:0]   scaled_p1,
    output logic [9:0]   scaled_p2,
    output logic [31:0]  qk_score,
    output logic [9:0]   qk_scale,
    output logic         done,
    output logic         numeric_overflow_o
);
    genvar i;

    logic [8:0] p1_comb [0:31];
    logic [8:0] p2_comb [0:31];
    logic [8:0] p1_r    [0:31];
    logic [8:0] p2_r    [0:31];

    generate
        for (i = 0; i < 32; i = i + 1) begin : block1_mul
            e2m1_mul u_mul (
                .q(q1[4*i +: 4]),
                .k(k1[4*i +: 4]),
                .p(p1_comb[i])
            );
        end
        for (i = 0; i < 32; i = i + 1) begin : block2_mul
            e2m1_mul u_mul (
                .q(q2[4*i +: 4]),
                .k(k2[4*i +: 4]),
                .p(p2_comb[i])
            );
        end
    endgenerate

    logic [8:0] scale_sum1, scale_sum2;
    logic [9:0] scaled_p1_comb, scaled_p2_comb;

    cla_adder #(.WIDTH(9)) u_scale_add1 (
        .A({1'b0, scale_q1}), .B({1'b0, scale_k1}), .Cin(1'b0),
        .Sum(scale_sum1), .Cout()
    );
    cla_adder #(.WIDTH(9)) u_scale_add2 (
        .A({1'b0, scale_q2}), .B({1'b0, scale_k2}), .Cin(1'b0),
        .Sum(scale_sum2), .Cout()
    );
    assign scaled_p1_comb = {{2{~scale_sum1[8]}}, scale_sum1[7:0]};
    assign scaled_p2_comb = {{2{~scale_sum2[8]}}, scale_sum2[7:0]};

    logic valid_s1, valid_s2;
    integer j;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s1 <= 1'b0;
            scaled_p1 <= '0;
            scaled_p2 <= '0;
            for (j = 0; j < 32; j = j + 1) begin
                p1_r[j] <= '0;
                p2_r[j] <= '0;
            end
        end else begin
            valid_s1 <= start;
            if (start) begin
                scaled_p1 <= scaled_p1_comb;
                scaled_p2 <= scaled_p2_comb;
                for (j = 0; j < 32; j = j + 1) begin
                    p1_r[j] <= p1_comb[j];
                    p2_r[j] <= p2_comb[j];
                end
            end
        end
    end

    logic [13:0] sum1_comb, sum2_comb;
    logic [9:0] shift_amount_comb;
    logic greater_scale1_comb, greater_scale2_comb, equal_comb;
    logic [9:0] qk_scale_comb;

    wallace_tree32x9 u_adder_tree1 (
        .p(p1_r), .sum(sum1_comb)
    );
    wallace_tree32x9 u_adder_tree2 (
        .p(p2_r), .sum(sum2_comb)
    );

    compare_scale_score u_compare_scale (
        .scale1(scaled_p1),
        .scale2(scaled_p2),
        .shift_amount(shift_amount_comb),
        .greater_scale1(greater_scale1_comb),
        .greater_scale2(greater_scale2_comb),
        .equal(equal_comb)
    );

    assign qk_scale_comb = greater_scale1_comb ? scaled_p2 : scaled_p1;

    logic [13:0] sum1_r, sum2_r;
    logic [9:0] shift_amount_r, qk_scale_r;
    logic greater_scale1_r, greater_scale2_r;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s2 <= 1'b0;
            sum1_r <= '0;
            sum2_r <= '0;
            shift_amount_r <= '0;
            greater_scale1_r <= 1'b0;
            greater_scale2_r <= 1'b0;
            qk_scale_r <= '0;
        end else begin
            valid_s2 <= valid_s1;
            if (valid_s1) begin
                sum1_r <= sum1_comb;
                sum2_r <= sum2_comb;
                shift_amount_r <= shift_amount_comb;
                greater_scale1_r <= greater_scale1_comb;
                greater_scale2_r <= greater_scale2_comb;
                qk_scale_r <= qk_scale_comb;
            end
        end
    end

    logic [31:0] sum1_32bit, sum2_32bit;
    logic [31:0] shifted_sum1, shifted_sum2;
    logic [31:0] aligned_sum1, aligned_sum2;

    logic shift_overflow;
    logic [31:0] fit_mask, sign_diff1, sign_diff2;

    assign sum1_32bit = {{18{sum1_r[13]}}, sum1_r};
    assign sum2_32bit = {{18{sum2_r[13]}}, sum2_r};

    sll32 u_shift_sum1 (
        .i_data    (sum1_32bit),
        .i_shiftla (shift_amount_r),
        .o_data    (shifted_sum1)
    );

    sll32 u_shift_sum2 (
        .i_data    (sum2_32bit),
        .i_shiftla (shift_amount_r),
        .o_data    (shifted_sum2)
    );

    srl32 u_fit_mask (
        .i_data(32'h7FFFFFFF), .i_shiftla(shift_amount_r), .o_data(fit_mask)
    );
    assign sign_diff1 = sum1_32bit ^ {32{sum1_32bit[31]}};
    assign sign_diff2 = sum2_32bit ^ {32{sum2_32bit[31]}};
    assign shift_overflow = (|shift_amount_r[9:5]) |
        (greater_scale1_r && (|(sign_diff1 & ~fit_mask))) |
        (greater_scale2_r && (|(sign_diff2 & ~fit_mask)));

    assign aligned_sum1 =
        greater_scale1_r ? shifted_sum1 : sum1_32bit;

    assign aligned_sum2 =
        greater_scale2_r ? shifted_sum2 : sum2_32bit;

    logic [31:0] qk_score_comb;
    logic cout_final;
    logic sum_overflow, numeric_overflow;
    assign sum_overflow = ~(aligned_sum1[31] ^ aligned_sum2[31]) &
                            (qk_score_comb[31] ^ aligned_sum1[31]);
    assign numeric_overflow = shift_overflow | sum_overflow;

		cla_adder #(.WIDTH(32)) u_final_add (
			 .A    (aligned_sum1),
			 .B    (aligned_sum2),
			 .Cin  (1'b0),
			 .Sum  (qk_score_comb),
			 .Cout (cout_final)
		);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            qk_score <= '0;
            qk_scale <= '0;
            done     <= 1'b0;
            numeric_overflow_o <= 1'b0;
        end else begin
            done <= valid_s2;

            if (valid_s2) begin
                qk_score <= numeric_overflow ? 32'b0 : qk_score_comb;
                numeric_overflow_o <= numeric_overflow;
                qk_scale <= qk_scale_r;
            end
        end
    end

endmodule

// Adds 32 signed 9-bit products with a Wallace tree.
module wallace_tree32x9 (
    input  logic [8:0] p [0:31],
    output logic [13:0] sum
);
    genvar i;
    logic [31:0] col0_0, col0_1, col0_2, col0_3, col0_4;
    logic [31:0] col0_5, col0_6, col0_7, col0_8;
    generate
        for (i = 0; i < 32; i = i + 1) begin : input_bits
            assign col0_0[i] = p[i][0];
            assign col0_1[i] = p[i][1];
            assign col0_2[i] = p[i][2];
            assign col0_3[i] = p[i][3];
            assign col0_4[i] = p[i][4];
            assign col0_5[i] = p[i][5];
            assign col0_6[i] = p[i][6];
            assign col0_7[i] = p[i][7];
            assign col0_8[i] = ~p[i][8];
        end
    endgenerate
    logic [0:0] col0_13;
    assign col0_13 = 1'b1;

    logic [11:0] col1_0;
    logic [21:0] col1_1;
    logic [21:0] col1_2;
    logic [21:0] col1_3;
    logic [21:0] col1_4;
    logic [21:0] col1_5;
    logic [21:0] col1_6;
    logic [21:0] col1_7;
    logic [21:0] col1_8;
    logic [9:0] col1_9;
    logic [0:0] col1_13;
    generate
        for (i = 0; i < 10; i = i + 1) begin : L1_C0
            fa u_fa (.a(col0_0[3*i]), .b(col0_0[3*i+1]), .cin(col0_0[3*i+2]),
                     .s(col1_0[i]), .cout(col1_1[12+i]));
        end
        assign col1_0[10 +: 2] = col0_0[30 +: 2];
        for (i = 0; i < 10; i = i + 1) begin : L1_C1
            fa u_fa (.a(col0_1[3*i]), .b(col0_1[3*i+1]), .cin(col0_1[3*i+2]),
                     .s(col1_1[i]), .cout(col1_2[12+i]));
        end
        assign col1_1[10 +: 2] = col0_1[30 +: 2];
        for (i = 0; i < 10; i = i + 1) begin : L1_C2
            fa u_fa (.a(col0_2[3*i]), .b(col0_2[3*i+1]), .cin(col0_2[3*i+2]),
                     .s(col1_2[i]), .cout(col1_3[12+i]));
        end
        assign col1_2[10 +: 2] = col0_2[30 +: 2];
        for (i = 0; i < 10; i = i + 1) begin : L1_C3
            fa u_fa (.a(col0_3[3*i]), .b(col0_3[3*i+1]), .cin(col0_3[3*i+2]),
                     .s(col1_3[i]), .cout(col1_4[12+i]));
        end
        assign col1_3[10 +: 2] = col0_3[30 +: 2];
        for (i = 0; i < 10; i = i + 1) begin : L1_C4
            fa u_fa (.a(col0_4[3*i]), .b(col0_4[3*i+1]), .cin(col0_4[3*i+2]),
                     .s(col1_4[i]), .cout(col1_5[12+i]));
        end
        assign col1_4[10 +: 2] = col0_4[30 +: 2];
        for (i = 0; i < 10; i = i + 1) begin : L1_C5
            fa u_fa (.a(col0_5[3*i]), .b(col0_5[3*i+1]), .cin(col0_5[3*i+2]),
                     .s(col1_5[i]), .cout(col1_6[12+i]));
        end
        assign col1_5[10 +: 2] = col0_5[30 +: 2];
        for (i = 0; i < 10; i = i + 1) begin : L1_C6
            fa u_fa (.a(col0_6[3*i]), .b(col0_6[3*i+1]), .cin(col0_6[3*i+2]),
                     .s(col1_6[i]), .cout(col1_7[12+i]));
        end
        assign col1_6[10 +: 2] = col0_6[30 +: 2];
        for (i = 0; i < 10; i = i + 1) begin : L1_C7
            fa u_fa (.a(col0_7[3*i]), .b(col0_7[3*i+1]), .cin(col0_7[3*i+2]),
                     .s(col1_7[i]), .cout(col1_8[12+i]));
        end
        assign col1_7[10 +: 2] = col0_7[30 +: 2];
        for (i = 0; i < 10; i = i + 1) begin : L1_C8
            fa u_fa (.a(col0_8[3*i]), .b(col0_8[3*i+1]), .cin(col0_8[3*i+2]),
                     .s(col1_8[i]), .cout(col1_9[0+i]));
        end
        assign col1_8[10 +: 2] = col0_8[30 +: 2];
        assign col1_13[0 +: 1] = col0_13[0 +: 1];
    endgenerate

    logic [3:0] col2_0;
    logic [11:0] col2_1;
    logic [14:0] col2_2;
    logic [14:0] col2_3;
    logic [14:0] col2_4;
    logic [14:0] col2_5;
    logic [14:0] col2_6;
    logic [14:0] col2_7;
    logic [14:0] col2_8;
    logic [10:0] col2_9;
    logic [2:0] col2_10;
    logic [0:0] col2_13;
    generate
        for (i = 0; i < 4; i = i + 1) begin : L2_C0
            fa u_fa (.a(col1_0[3*i]), .b(col1_0[3*i+1]), .cin(col1_0[3*i+2]),
                     .s(col2_0[i]), .cout(col2_1[8+i]));
        end
        for (i = 0; i < 7; i = i + 1) begin : L2_C1
            fa u_fa (.a(col1_1[3*i]), .b(col1_1[3*i+1]), .cin(col1_1[3*i+2]),
                     .s(col2_1[i]), .cout(col2_2[8+i]));
        end
        assign col2_1[7 +: 1] = col1_1[21 +: 1];
        for (i = 0; i < 7; i = i + 1) begin : L2_C2
            fa u_fa (.a(col1_2[3*i]), .b(col1_2[3*i+1]), .cin(col1_2[3*i+2]),
                     .s(col2_2[i]), .cout(col2_3[8+i]));
        end
        assign col2_2[7 +: 1] = col1_2[21 +: 1];
        for (i = 0; i < 7; i = i + 1) begin : L2_C3
            fa u_fa (.a(col1_3[3*i]), .b(col1_3[3*i+1]), .cin(col1_3[3*i+2]),
                     .s(col2_3[i]), .cout(col2_4[8+i]));
        end
        assign col2_3[7 +: 1] = col1_3[21 +: 1];
        for (i = 0; i < 7; i = i + 1) begin : L2_C4
            fa u_fa (.a(col1_4[3*i]), .b(col1_4[3*i+1]), .cin(col1_4[3*i+2]),
                     .s(col2_4[i]), .cout(col2_5[8+i]));
        end
        assign col2_4[7 +: 1] = col1_4[21 +: 1];
        for (i = 0; i < 7; i = i + 1) begin : L2_C5
            fa u_fa (.a(col1_5[3*i]), .b(col1_5[3*i+1]), .cin(col1_5[3*i+2]),
                     .s(col2_5[i]), .cout(col2_6[8+i]));
        end
        assign col2_5[7 +: 1] = col1_5[21 +: 1];
        for (i = 0; i < 7; i = i + 1) begin : L2_C6
            fa u_fa (.a(col1_6[3*i]), .b(col1_6[3*i+1]), .cin(col1_6[3*i+2]),
                     .s(col2_6[i]), .cout(col2_7[8+i]));
        end
        assign col2_6[7 +: 1] = col1_6[21 +: 1];
        for (i = 0; i < 7; i = i + 1) begin : L2_C7
            fa u_fa (.a(col1_7[3*i]), .b(col1_7[3*i+1]), .cin(col1_7[3*i+2]),
                     .s(col2_7[i]), .cout(col2_8[8+i]));
        end
        assign col2_7[7 +: 1] = col1_7[21 +: 1];
        for (i = 0; i < 7; i = i + 1) begin : L2_C8
            fa u_fa (.a(col1_8[3*i]), .b(col1_8[3*i+1]), .cin(col1_8[3*i+2]),
                     .s(col2_8[i]), .cout(col2_9[4+i]));
        end
        assign col2_8[7 +: 1] = col1_8[21 +: 1];
        for (i = 0; i < 3; i = i + 1) begin : L2_C9
            fa u_fa (.a(col1_9[3*i]), .b(col1_9[3*i+1]), .cin(col1_9[3*i+2]),
                     .s(col2_9[i]), .cout(col2_10[0+i]));
        end
        assign col2_9[3 +: 1] = col1_9[9 +: 1];
        assign col2_13[0 +: 1] = col1_13[0 +: 1];
    endgenerate

    logic [1:0] col3_0;
    logic [4:0] col3_1;
    logic [8:0] col3_2;
    logic [9:0] col3_3;
    logic [9:0] col3_4;
    logic [9:0] col3_5;
    logic [9:0] col3_6;
    logic [9:0] col3_7;
    logic [9:0] col3_8;
    logic [9:0] col3_9;
    logic [3:0] col3_10;
    logic [0:0] col3_11;
    logic [0:0] col3_13;
    generate
        for (i = 0; i < 1; i = i + 1) begin : L3_C0
            fa u_fa (.a(col2_0[3*i]), .b(col2_0[3*i+1]), .cin(col2_0[3*i+2]),
                     .s(col3_0[i]), .cout(col3_1[4+i]));
        end
        assign col3_0[1 +: 1] = col2_0[3 +: 1];
        for (i = 0; i < 4; i = i + 1) begin : L3_C1
            fa u_fa (.a(col2_1[3*i]), .b(col2_1[3*i+1]), .cin(col2_1[3*i+2]),
                     .s(col3_1[i]), .cout(col3_2[5+i]));
        end
        for (i = 0; i < 5; i = i + 1) begin : L3_C2
            fa u_fa (.a(col2_2[3*i]), .b(col2_2[3*i+1]), .cin(col2_2[3*i+2]),
                     .s(col3_2[i]), .cout(col3_3[5+i]));
        end
        for (i = 0; i < 5; i = i + 1) begin : L3_C3
            fa u_fa (.a(col2_3[3*i]), .b(col2_3[3*i+1]), .cin(col2_3[3*i+2]),
                     .s(col3_3[i]), .cout(col3_4[5+i]));
        end
        for (i = 0; i < 5; i = i + 1) begin : L3_C4
            fa u_fa (.a(col2_4[3*i]), .b(col2_4[3*i+1]), .cin(col2_4[3*i+2]),
                     .s(col3_4[i]), .cout(col3_5[5+i]));
        end
        for (i = 0; i < 5; i = i + 1) begin : L3_C5
            fa u_fa (.a(col2_5[3*i]), .b(col2_5[3*i+1]), .cin(col2_5[3*i+2]),
                     .s(col3_5[i]), .cout(col3_6[5+i]));
        end
        for (i = 0; i < 5; i = i + 1) begin : L3_C6
            fa u_fa (.a(col2_6[3*i]), .b(col2_6[3*i+1]), .cin(col2_6[3*i+2]),
                     .s(col3_6[i]), .cout(col3_7[5+i]));
        end
        for (i = 0; i < 5; i = i + 1) begin : L3_C7
            fa u_fa (.a(col2_7[3*i]), .b(col2_7[3*i+1]), .cin(col2_7[3*i+2]),
                     .s(col3_7[i]), .cout(col3_8[5+i]));
        end
        for (i = 0; i < 5; i = i + 1) begin : L3_C8
            fa u_fa (.a(col2_8[3*i]), .b(col2_8[3*i+1]), .cin(col2_8[3*i+2]),
                     .s(col3_8[i]), .cout(col3_9[5+i]));
        end
        for (i = 0; i < 3; i = i + 1) begin : L3_C9
            fa u_fa (.a(col2_9[3*i]), .b(col2_9[3*i+1]), .cin(col2_9[3*i+2]),
                     .s(col3_9[i]), .cout(col3_10[1+i]));
        end
        assign col3_9[3 +: 2] = col2_9[9 +: 2];
        for (i = 0; i < 1; i = i + 1) begin : L3_C10
            fa u_fa (.a(col2_10[3*i]), .b(col2_10[3*i+1]), .cin(col2_10[3*i+2]),
                     .s(col3_10[i]), .cout(col3_11[0+i]));
        end
        assign col3_13[0 +: 1] = col2_13[0 +: 1];
    endgenerate

    logic [1:0] col4_0;
    logic [2:0] col4_1;
    logic [3:0] col4_2;
    logic [6:0] col4_3;
    logic [6:0] col4_4;
    logic [6:0] col4_5;
    logic [6:0] col4_6;
    logic [6:0] col4_7;
    logic [6:0] col4_8;
    logic [6:0] col4_9;
    logic [4:0] col4_10;
    logic [1:0] col4_11;
    logic [0:0] col4_13;
    generate
        assign col4_0[0 +: 2] = col3_0[0 +: 2];
        for (i = 0; i < 1; i = i + 1) begin : L4_C1
            fa u_fa (.a(col3_1[3*i]), .b(col3_1[3*i+1]), .cin(col3_1[3*i+2]),
                     .s(col4_1[i]), .cout(col4_2[3+i]));
        end
        assign col4_1[1 +: 2] = col3_1[3 +: 2];
        for (i = 0; i < 3; i = i + 1) begin : L4_C2
            fa u_fa (.a(col3_2[3*i]), .b(col3_2[3*i+1]), .cin(col3_2[3*i+2]),
                     .s(col4_2[i]), .cout(col4_3[4+i]));
        end
        for (i = 0; i < 3; i = i + 1) begin : L4_C3
            fa u_fa (.a(col3_3[3*i]), .b(col3_3[3*i+1]), .cin(col3_3[3*i+2]),
                     .s(col4_3[i]), .cout(col4_4[4+i]));
        end
        assign col4_3[3 +: 1] = col3_3[9 +: 1];
        for (i = 0; i < 3; i = i + 1) begin : L4_C4
            fa u_fa (.a(col3_4[3*i]), .b(col3_4[3*i+1]), .cin(col3_4[3*i+2]),
                     .s(col4_4[i]), .cout(col4_5[4+i]));
        end
        assign col4_4[3 +: 1] = col3_4[9 +: 1];
        for (i = 0; i < 3; i = i + 1) begin : L4_C5
            fa u_fa (.a(col3_5[3*i]), .b(col3_5[3*i+1]), .cin(col3_5[3*i+2]),
                     .s(col4_5[i]), .cout(col4_6[4+i]));
        end
        assign col4_5[3 +: 1] = col3_5[9 +: 1];
        for (i = 0; i < 3; i = i + 1) begin : L4_C6
            fa u_fa (.a(col3_6[3*i]), .b(col3_6[3*i+1]), .cin(col3_6[3*i+2]),
                     .s(col4_6[i]), .cout(col4_7[4+i]));
        end
        assign col4_6[3 +: 1] = col3_6[9 +: 1];
        for (i = 0; i < 3; i = i + 1) begin : L4_C7
            fa u_fa (.a(col3_7[3*i]), .b(col3_7[3*i+1]), .cin(col3_7[3*i+2]),
                     .s(col4_7[i]), .cout(col4_8[4+i]));
        end
        assign col4_7[3 +: 1] = col3_7[9 +: 1];
        for (i = 0; i < 3; i = i + 1) begin : L4_C8
            fa u_fa (.a(col3_8[3*i]), .b(col3_8[3*i+1]), .cin(col3_8[3*i+2]),
                     .s(col4_8[i]), .cout(col4_9[4+i]));
        end
        assign col4_8[3 +: 1] = col3_8[9 +: 1];
        for (i = 0; i < 3; i = i + 1) begin : L4_C9
            fa u_fa (.a(col3_9[3*i]), .b(col3_9[3*i+1]), .cin(col3_9[3*i+2]),
                     .s(col4_9[i]), .cout(col4_10[2+i]));
        end
        assign col4_9[3 +: 1] = col3_9[9 +: 1];
        for (i = 0; i < 1; i = i + 1) begin : L4_C10
            fa u_fa (.a(col3_10[3*i]), .b(col3_10[3*i+1]), .cin(col3_10[3*i+2]),
                     .s(col4_10[i]), .cout(col4_11[1+i]));
        end
        assign col4_10[1 +: 1] = col3_10[3 +: 1];
        assign col4_11[0 +: 1] = col3_11[0 +: 1];
        assign col4_13[0 +: 1] = col3_13[0 +: 1];
    endgenerate

    logic [1:0] col5_0;
    logic [0:0] col5_1;
    logic [2:0] col5_2;
    logic [3:0] col5_3;
    logic [4:0] col5_4;
    logic [4:0] col5_5;
    logic [4:0] col5_6;
    logic [4:0] col5_7;
    logic [4:0] col5_8;
    logic [4:0] col5_9;
    logic [4:0] col5_10;
    logic [2:0] col5_11;
    logic [0:0] col5_13;
    generate
        assign col5_0[0 +: 2] = col4_0[0 +: 2];
        for (i = 0; i < 1; i = i + 1) begin : L5_C1
            fa u_fa (.a(col4_1[3*i]), .b(col4_1[3*i+1]), .cin(col4_1[3*i+2]),
                     .s(col5_1[i]), .cout(col5_2[2+i]));
        end
        for (i = 0; i < 1; i = i + 1) begin : L5_C2
            fa u_fa (.a(col4_2[3*i]), .b(col4_2[3*i+1]), .cin(col4_2[3*i+2]),
                     .s(col5_2[i]), .cout(col5_3[3+i]));
        end
        assign col5_2[1 +: 1] = col4_2[3 +: 1];
        for (i = 0; i < 2; i = i + 1) begin : L5_C3
            fa u_fa (.a(col4_3[3*i]), .b(col4_3[3*i+1]), .cin(col4_3[3*i+2]),
                     .s(col5_3[i]), .cout(col5_4[3+i]));
        end
        assign col5_3[2 +: 1] = col4_3[6 +: 1];
        for (i = 0; i < 2; i = i + 1) begin : L5_C4
            fa u_fa (.a(col4_4[3*i]), .b(col4_4[3*i+1]), .cin(col4_4[3*i+2]),
                     .s(col5_4[i]), .cout(col5_5[3+i]));
        end
        assign col5_4[2 +: 1] = col4_4[6 +: 1];
        for (i = 0; i < 2; i = i + 1) begin : L5_C5
            fa u_fa (.a(col4_5[3*i]), .b(col4_5[3*i+1]), .cin(col4_5[3*i+2]),
                     .s(col5_5[i]), .cout(col5_6[3+i]));
        end
        assign col5_5[2 +: 1] = col4_5[6 +: 1];
        for (i = 0; i < 2; i = i + 1) begin : L5_C6
            fa u_fa (.a(col4_6[3*i]), .b(col4_6[3*i+1]), .cin(col4_6[3*i+2]),
                     .s(col5_6[i]), .cout(col5_7[3+i]));
        end
        assign col5_6[2 +: 1] = col4_6[6 +: 1];
        for (i = 0; i < 2; i = i + 1) begin : L5_C7
            fa u_fa (.a(col4_7[3*i]), .b(col4_7[3*i+1]), .cin(col4_7[3*i+2]),
                     .s(col5_7[i]), .cout(col5_8[3+i]));
        end
        assign col5_7[2 +: 1] = col4_7[6 +: 1];
        for (i = 0; i < 2; i = i + 1) begin : L5_C8
            fa u_fa (.a(col4_8[3*i]), .b(col4_8[3*i+1]), .cin(col4_8[3*i+2]),
                     .s(col5_8[i]), .cout(col5_9[3+i]));
        end
        assign col5_8[2 +: 1] = col4_8[6 +: 1];
        for (i = 0; i < 2; i = i + 1) begin : L5_C9
            fa u_fa (.a(col4_9[3*i]), .b(col4_9[3*i+1]), .cin(col4_9[3*i+2]),
                     .s(col5_9[i]), .cout(col5_10[3+i]));
        end
        assign col5_9[2 +: 1] = col4_9[6 +: 1];
        for (i = 0; i < 1; i = i + 1) begin : L5_C10
            fa u_fa (.a(col4_10[3*i]), .b(col4_10[3*i+1]), .cin(col4_10[3*i+2]),
                     .s(col5_10[i]), .cout(col5_11[2+i]));
        end
        assign col5_10[1 +: 2] = col4_10[3 +: 2];
        assign col5_11[0 +: 2] = col4_11[0 +: 2];
        assign col5_13[0 +: 1] = col4_13[0 +: 1];
    endgenerate

    logic [1:0] col6_0;
    logic [0:0] col6_1;
    logic [0:0] col6_2;
    logic [2:0] col6_3;
    logic [3:0] col6_4;
    logic [3:0] col6_5;
    logic [3:0] col6_6;
    logic [3:0] col6_7;
    logic [3:0] col6_8;
    logic [3:0] col6_9;
    logic [3:0] col6_10;
    logic [1:0] col6_11;
    logic [0:0] col6_12;
    logic [0:0] col6_13;
    generate
        assign col6_0[0 +: 2] = col5_0[0 +: 2];
        assign col6_1[0 +: 1] = col5_1[0 +: 1];
        for (i = 0; i < 1; i = i + 1) begin : L6_C2
            fa u_fa (.a(col5_2[3*i]), .b(col5_2[3*i+1]), .cin(col5_2[3*i+2]),
                     .s(col6_2[i]), .cout(col6_3[2+i]));
        end
        for (i = 0; i < 1; i = i + 1) begin : L6_C3
            fa u_fa (.a(col5_3[3*i]), .b(col5_3[3*i+1]), .cin(col5_3[3*i+2]),
                     .s(col6_3[i]), .cout(col6_4[3+i]));
        end
        assign col6_3[1 +: 1] = col5_3[3 +: 1];
        for (i = 0; i < 1; i = i + 1) begin : L6_C4
            fa u_fa (.a(col5_4[3*i]), .b(col5_4[3*i+1]), .cin(col5_4[3*i+2]),
                     .s(col6_4[i]), .cout(col6_5[3+i]));
        end
        assign col6_4[1 +: 2] = col5_4[3 +: 2];
        for (i = 0; i < 1; i = i + 1) begin : L6_C5
            fa u_fa (.a(col5_5[3*i]), .b(col5_5[3*i+1]), .cin(col5_5[3*i+2]),
                     .s(col6_5[i]), .cout(col6_6[3+i]));
        end
        assign col6_5[1 +: 2] = col5_5[3 +: 2];
        for (i = 0; i < 1; i = i + 1) begin : L6_C6
            fa u_fa (.a(col5_6[3*i]), .b(col5_6[3*i+1]), .cin(col5_6[3*i+2]),
                     .s(col6_6[i]), .cout(col6_7[3+i]));
        end
        assign col6_6[1 +: 2] = col5_6[3 +: 2];
        for (i = 0; i < 1; i = i + 1) begin : L6_C7
            fa u_fa (.a(col5_7[3*i]), .b(col5_7[3*i+1]), .cin(col5_7[3*i+2]),
                     .s(col6_7[i]), .cout(col6_8[3+i]));
        end
        assign col6_7[1 +: 2] = col5_7[3 +: 2];
        for (i = 0; i < 1; i = i + 1) begin : L6_C8
            fa u_fa (.a(col5_8[3*i]), .b(col5_8[3*i+1]), .cin(col5_8[3*i+2]),
                     .s(col6_8[i]), .cout(col6_9[3+i]));
        end
        assign col6_8[1 +: 2] = col5_8[3 +: 2];
        for (i = 0; i < 1; i = i + 1) begin : L6_C9
            fa u_fa (.a(col5_9[3*i]), .b(col5_9[3*i+1]), .cin(col5_9[3*i+2]),
                     .s(col6_9[i]), .cout(col6_10[3+i]));
        end
        assign col6_9[1 +: 2] = col5_9[3 +: 2];
        for (i = 0; i < 1; i = i + 1) begin : L6_C10
            fa u_fa (.a(col5_10[3*i]), .b(col5_10[3*i+1]), .cin(col5_10[3*i+2]),
                     .s(col6_10[i]), .cout(col6_11[1+i]));
        end
        assign col6_10[1 +: 2] = col5_10[3 +: 2];
        for (i = 0; i < 1; i = i + 1) begin : L6_C11
            fa u_fa (.a(col5_11[3*i]), .b(col5_11[3*i+1]), .cin(col5_11[3*i+2]),
                     .s(col6_11[i]), .cout(col6_12[0+i]));
        end
        assign col6_13[0 +: 1] = col5_13[0 +: 1];
    endgenerate

    logic [1:0] col7_0;
    logic [0:0] col7_1;
    logic [0:0] col7_2;
    logic [0:0] col7_3;
    logic [2:0] col7_4;
    logic [2:0] col7_5;
    logic [2:0] col7_6;
    logic [2:0] col7_7;
    logic [2:0] col7_8;
    logic [2:0] col7_9;
    logic [2:0] col7_10;
    logic [2:0] col7_11;
    logic [0:0] col7_12;
    logic [0:0] col7_13;
    generate
        assign col7_0[0 +: 2] = col6_0[0 +: 2];
        assign col7_1[0 +: 1] = col6_1[0 +: 1];
        assign col7_2[0 +: 1] = col6_2[0 +: 1];
        for (i = 0; i < 1; i = i + 1) begin : L7_C3
            fa u_fa (.a(col6_3[3*i]), .b(col6_3[3*i+1]), .cin(col6_3[3*i+2]),
                     .s(col7_3[i]), .cout(col7_4[2+i]));
        end
        for (i = 0; i < 1; i = i + 1) begin : L7_C4
            fa u_fa (.a(col6_4[3*i]), .b(col6_4[3*i+1]), .cin(col6_4[3*i+2]),
                     .s(col7_4[i]), .cout(col7_5[2+i]));
        end
        assign col7_4[1 +: 1] = col6_4[3 +: 1];
        for (i = 0; i < 1; i = i + 1) begin : L7_C5
            fa u_fa (.a(col6_5[3*i]), .b(col6_5[3*i+1]), .cin(col6_5[3*i+2]),
                     .s(col7_5[i]), .cout(col7_6[2+i]));
        end
        assign col7_5[1 +: 1] = col6_5[3 +: 1];
        for (i = 0; i < 1; i = i + 1) begin : L7_C6
            fa u_fa (.a(col6_6[3*i]), .b(col6_6[3*i+1]), .cin(col6_6[3*i+2]),
                     .s(col7_6[i]), .cout(col7_7[2+i]));
        end
        assign col7_6[1 +: 1] = col6_6[3 +: 1];
        for (i = 0; i < 1; i = i + 1) begin : L7_C7
            fa u_fa (.a(col6_7[3*i]), .b(col6_7[3*i+1]), .cin(col6_7[3*i+2]),
                     .s(col7_7[i]), .cout(col7_8[2+i]));
        end
        assign col7_7[1 +: 1] = col6_7[3 +: 1];
        for (i = 0; i < 1; i = i + 1) begin : L7_C8
            fa u_fa (.a(col6_8[3*i]), .b(col6_8[3*i+1]), .cin(col6_8[3*i+2]),
                     .s(col7_8[i]), .cout(col7_9[2+i]));
        end
        assign col7_8[1 +: 1] = col6_8[3 +: 1];
        for (i = 0; i < 1; i = i + 1) begin : L7_C9
            fa u_fa (.a(col6_9[3*i]), .b(col6_9[3*i+1]), .cin(col6_9[3*i+2]),
                     .s(col7_9[i]), .cout(col7_10[2+i]));
        end
        assign col7_9[1 +: 1] = col6_9[3 +: 1];
        for (i = 0; i < 1; i = i + 1) begin : L7_C10
            fa u_fa (.a(col6_10[3*i]), .b(col6_10[3*i+1]), .cin(col6_10[3*i+2]),
                     .s(col7_10[i]), .cout(col7_11[2+i]));
        end
        assign col7_10[1 +: 1] = col6_10[3 +: 1];
        assign col7_11[0 +: 2] = col6_11[0 +: 2];
        assign col7_12[0 +: 1] = col6_12[0 +: 1];
        assign col7_13[0 +: 1] = col6_13[0 +: 1];
    endgenerate

    logic [1:0] col8_0;
    logic [0:0] col8_1;
    logic [0:0] col8_2;
    logic [0:0] col8_3;
    logic [0:0] col8_4;
    logic [1:0] col8_5;
    logic [1:0] col8_6;
    logic [1:0] col8_7;
    logic [1:0] col8_8;
    logic [1:0] col8_9;
    logic [1:0] col8_10;
    logic [1:0] col8_11;
    logic [1:0] col8_12;
    logic [0:0] col8_13;
    generate
        assign col8_0[0 +: 2] = col7_0[0 +: 2];
        assign col8_1[0 +: 1] = col7_1[0 +: 1];
        assign col8_2[0 +: 1] = col7_2[0 +: 1];
        assign col8_3[0 +: 1] = col7_3[0 +: 1];
        for (i = 0; i < 1; i = i + 1) begin : L8_C4
            fa u_fa (.a(col7_4[3*i]), .b(col7_4[3*i+1]), .cin(col7_4[3*i+2]),
                     .s(col8_4[i]), .cout(col8_5[1+i]));
        end
        for (i = 0; i < 1; i = i + 1) begin : L8_C5
            fa u_fa (.a(col7_5[3*i]), .b(col7_5[3*i+1]), .cin(col7_5[3*i+2]),
                     .s(col8_5[i]), .cout(col8_6[1+i]));
        end
        for (i = 0; i < 1; i = i + 1) begin : L8_C6
            fa u_fa (.a(col7_6[3*i]), .b(col7_6[3*i+1]), .cin(col7_6[3*i+2]),
                     .s(col8_6[i]), .cout(col8_7[1+i]));
        end
        for (i = 0; i < 1; i = i + 1) begin : L8_C7
            fa u_fa (.a(col7_7[3*i]), .b(col7_7[3*i+1]), .cin(col7_7[3*i+2]),
                     .s(col8_7[i]), .cout(col8_8[1+i]));
        end
        for (i = 0; i < 1; i = i + 1) begin : L8_C8
            fa u_fa (.a(col7_8[3*i]), .b(col7_8[3*i+1]), .cin(col7_8[3*i+2]),
                     .s(col8_8[i]), .cout(col8_9[1+i]));
        end
        for (i = 0; i < 1; i = i + 1) begin : L8_C9
            fa u_fa (.a(col7_9[3*i]), .b(col7_9[3*i+1]), .cin(col7_9[3*i+2]),
                     .s(col8_9[i]), .cout(col8_10[1+i]));
        end
        for (i = 0; i < 1; i = i + 1) begin : L8_C10
            fa u_fa (.a(col7_10[3*i]), .b(col7_10[3*i+1]), .cin(col7_10[3*i+2]),
                     .s(col8_10[i]), .cout(col8_11[1+i]));
        end
        for (i = 0; i < 1; i = i + 1) begin : L8_C11
            fa u_fa (.a(col7_11[3*i]), .b(col7_11[3*i+1]), .cin(col7_11[3*i+2]),
                     .s(col8_11[i]), .cout(col8_12[1+i]));
        end
        assign col8_12[0 +: 1] = col7_12[0 +: 1];
        assign col8_13[0 +: 1] = col7_13[0 +: 1];
    endgenerate

    logic [13:0] row_sum, row_carry;
    assign row_sum[0] = col8_0[0];
    assign row_carry[0] = col8_0[1];
    assign row_sum[1] = col8_1[0];
    assign row_carry[1] = 1'b0;
    assign row_sum[2] = col8_2[0];
    assign row_carry[2] = 1'b0;
    assign row_sum[3] = col8_3[0];
    assign row_carry[3] = 1'b0;
    assign row_sum[4] = col8_4[0];
    assign row_carry[4] = 1'b0;
    assign row_sum[5] = col8_5[0];
    assign row_carry[5] = col8_5[1];
    assign row_sum[6] = col8_6[0];
    assign row_carry[6] = col8_6[1];
    assign row_sum[7] = col8_7[0];
    assign row_carry[7] = col8_7[1];
    assign row_sum[8] = col8_8[0];
    assign row_carry[8] = col8_8[1];
    assign row_sum[9] = col8_9[0];
    assign row_carry[9] = col8_9[1];
    assign row_sum[10] = col8_10[0];
    assign row_carry[10] = col8_10[1];
    assign row_sum[11] = col8_11[0];
    assign row_carry[11] = col8_11[1];
    assign row_sum[12] = col8_12[0];
    assign row_carry[12] = col8_12[1];
    assign row_sum[13] = col8_13[0];
    assign row_carry[13] = 1'b0;
    cla_adder #(.WIDTH(14)) u_final_add (
        .A(row_sum), .B(row_carry), .Cin(1'b0), .Sum(sum), .Cout()
    );
endmodule
