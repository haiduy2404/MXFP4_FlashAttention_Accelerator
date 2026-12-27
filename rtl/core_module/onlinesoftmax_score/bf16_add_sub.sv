// BF16 adder/subtractor, S=1 means A-B. Round to nearest even.
// One register in the middle: align and add, then normalize and round.
module bf16_add_sub (
    input logic clk,
    input logic rst_n,
    input logic capture_i,
    input logic [15:0] A,
    input logic [15:0] B,
    input logic S,
    output logic [15:0] result
);
    logic [8:0] exp_diff;
    logic [7:0] final_exp;
    logic [7:0] bigger_mant, smaller_mant;
    logic a_ge_b, op_sub, signB_eff, norm_sign;
    logic [11:0] extended_bigger_mant, shifted_mant, small2s, result_mant;
    logic mant_cout;

    bf16_exp_compare u_exp_cmp (
        .exp_a(A[14:7]), .exp_b(B[14:7]),
        .exp_diff(exp_diff), .final_exp(final_exp)
    );

    bf16_mantissa_select u_mant_sel (
        .Fract_A(A[6:0]), .Fract_B(B[6:0]),
        .Exp_A(A[14:7]), .Exp_B(B[14:7]),
        .Exp_diff(exp_diff),
        .Bigger_mant(bigger_mant), .Smaller_mant(smaller_mant),
        .a_ge_b(a_ge_b)
    );

    bf16_mantissa_align u_align (
        .smaller_mant(smaller_mant), .exp_diff(exp_diff),
        .shifted_mant(shifted_mant)
    );

    bf16_sign_control u_sign_ctrl (
        .signA(A[15]), .signB(B[15]), .S(S),
        .a_ge_b(a_ge_b),
        .op_sub(op_sub), .result_sign(norm_sign), .signB_eff(signB_eff)
    );

    assign extended_bigger_mant = {1'b0, bigger_mant, 3'b000};
    assign small2s = shifted_mant ^ {12{op_sub}};

    cla_adder #(.WIDTH(12)) u_mant_add_sub (
        .A(extended_bigger_mant), .B(small2s), .Cin(op_sub),
        .Sum(result_mant), .Cout(mant_cout)
    );

    logic A_zero, B_zero, A_inf, B_inf, A_nan, B_nan;
    logic [15:0] B_eff;
    logic special_valid;
    logic [15:0] special_result;

    assign A_zero = (A[14:0] == 15'b0);
    assign B_zero = (B[14:0] == 15'b0);
    assign A_inf  = (A[14:7] == 8'hFF) && (A[6:0] == 7'b0);
    assign B_inf  = (B[14:7] == 8'hFF) && (B[6:0] == 7'b0);
    assign A_nan  = (A[14:7] == 8'hFF) && (A[6:0] != 7'b0);
    assign B_nan  = (B[14:7] == 8'hFF) && (B[6:0] != 7'b0);
    assign B_eff  = {signB_eff, B[14:0]};

    assign special_valid =
        A_nan |
        B_nan |
        (A_inf & B_inf & op_sub) |
        A_inf |
        B_inf |
        (A_zero & B_zero) |
        A_zero |
        B_zero |
        (result_mant == 12'b0);

    assign special_result =
        A_nan                    ? {A[15], 8'hFF, 1'b1, A[5:0]} :
        B_nan                    ? {B[15], 8'hFF, 1'b1, B[5:0]} :
        (A_inf & B_inf & op_sub) ? 16'h7FC0 :
        A_inf                    ? A :
        B_inf                    ? B_eff :
        (A_zero & B_zero)        ? {A[15] & signB_eff, 15'b0} :
        A_zero                   ? B_eff :
        B_zero                   ? A :
                                   16'h0000;

    logic [11:0] result_mant_r;
    logic [7:0] final_exp_r;
    logic norm_sign_r;
    logic special_valid_r;
    logic [15:0] special_result_r;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            result_mant_r <= '0;
            final_exp_r <= '0;
            norm_sign_r <= '0;
            special_valid_r <= 1'b0;
            special_result_r <= '0;
        end else if (capture_i) begin
            result_mant_r <= result_mant;
            final_exp_r <= final_exp;
            norm_sign_r <= norm_sign;
            special_valid_r <= special_valid;
            special_result_r <= special_result;
        end
    end

    logic [6:0] norm_frac;
    logic [7:0] norm_exp;
    bf16_normalize u_norm (
        .Temp_mant(result_mant_r),
        .Final_exp(final_exp_r),
        .Result_frac(norm_frac),
        .Result_exp(norm_exp)
    );

    assign result = special_valid_r
                  ? special_result_r
                  : {norm_sign_r, norm_exp, norm_frac};
endmodule

module bf16_exp_compare (
    input  logic [7:0] exp_a,
    input  logic [7:0] exp_b,
    output logic [8:0] exp_diff,
    output logic [7:0] final_exp
);
    logic [7:0] ea, eb;
    logic [7:0] diff_sum;
    logic diff_cout;
    assign ea = (exp_a == 8'd0) ? 8'd1 : exp_a;
    assign eb = (exp_b == 8'd0) ? 8'd1 : exp_b;

    cla_8bit u_exp_sub (
        .A(ea), .B(~eb), .Cin(1'b1),
        .Sum(diff_sum), .Cout(diff_cout)
    );
    assign exp_diff = {~diff_cout, diff_sum};
    assign final_exp = diff_cout ? ea : eb;
endmodule

module bf16_mantissa_select (
    input  logic [6:0] Fract_A,
    input  logic [6:0] Fract_B,
    input  logic [7:0] Exp_A,
    input  logic [7:0] Exp_B,
    input  logic [8:0] Exp_diff,

    output logic [7:0] Bigger_mant,
    output logic [7:0] Smaller_mant,
    output logic       a_ge_b
);

    logic [7:0] mant_a, mant_b;

    logic mant_less;
    logic exp_equal;

    assign mant_a = {(|Exp_A), Fract_A};
    assign mant_b = {(|Exp_B), Fract_B};

    assign exp_equal = ~|Exp_diff[7:0];

    comparator #(.WIDTH(8)) u_mant_cmp (
        .i_a       (mant_a),
        .i_b       (mant_b),
        .i_unsigned(1'b1),

        .o_greater (),
        .o_less    (mant_less),
        .o_equal   ()
    );

    assign a_ge_b = exp_equal ?
                    ~mant_less : ~Exp_diff[8];

    assign Bigger_mant  = a_ge_b ? mant_a : mant_b;
    assign Smaller_mant = a_ge_b ? mant_b : mant_a;

endmodule

module bf16_mantissa_align (
    input  logic [7:0] smaller_mant,
    input  logic [8:0] exp_diff,
    output logic [11:0] shifted_mant
);

    logic [7:0]  exp_diff_abs;
    logic [7:0]  exp_diff_xor;
    logic [11:0] original_mant;
    logic [15:0] shifted_regular;
    logic [15:0] retained_mask;
    logic [11:0] discarded_mask;
    logic        sticky_lost;

    assign exp_diff_xor = exp_diff[7:0] ^ {8{exp_diff[8]}};

    cla_8bit u_abs_exp_diff (
        .A   (exp_diff_xor),
        .B   (8'd0),
        .Cin (exp_diff[8]),
        .Sum (exp_diff_abs),
        .Cout()
    );

    assign original_mant = {1'b0, smaller_mant, 3'b000};

    srl16 u_mant_shift (
        .i_data    ({4'b0, original_mant}),
        .i_shiftla ({2'b0, exp_diff_abs}),
        .o_data    (shifted_regular)
    );

    sll16 u_sticky_mask (
        .i_data    (16'hFFFF),
        .i_shiftla ({2'b0, exp_diff_abs}),
        .o_data    (retained_mask)
    );

    assign discarded_mask = ~retained_mask[11:0];

    assign sticky_lost = |(original_mant & discarded_mask);

    assign shifted_mant = {
        shifted_regular[11:1],
        shifted_regular[0] | sticky_lost
    };

endmodule

module bf16_sign_control (
    input  logic signA,
    input  logic signB,
    input  logic S,
    input  logic a_ge_b,
    output logic op_sub,
    output logic result_sign,
    output logic signB_eff
);
    assign signB_eff = signB ^ S;
    assign op_sub = signA ^ signB_eff;
    assign result_sign = a_ge_b ? signA : signB_eff;
endmodule

module bf16_normalize (
    input  logic [11:0] Temp_mant,
    input  logic [7:0]  Final_exp,

    output logic [6:0]  Result_frac,
    output logic [7:0]  Result_exp
);

    logic [11:0] norm_pre, norm;
    logic [15:0] norm_shifted;

    logic [8:0] exp_pre;
    logic [8:0] exp_norm;
    logic [8:0] exp_after_round;

    logic [3:0] leading_zeros;
    logic [3:0] shift_left;

    logic [7:0] exp_minus_one;
    logic [7:0] exp_minus_lz;

    logic [7:0] keep_mant;
    logic [7:0] rounded_sum;

    logic guard_bit;
    logic round_bit;
    logic sticky_bit;
    logic increment;
    logic rounded_cout;

    logic sticky_pre;

    logic sel_t1, sel_t2, sel_t3, sel_t4;
    logic [7:0] mux_t1;
    logic [3:0] mux_t2;
    logic [1:0] mux_t3;
    logic [3:0] lz_raw;
    logic lz_valid;

    logic [3:0] cmp_equal;
    logic exp_gt_lz;
    logic exp_pre_nonzero;
    logic [3:0] shift_limit;

    logic exp_round_carry;

    logic exp_norm_saturated;
    logic exp_rounded_saturated;
    logic exp_norm_is_one;
    logic norm_zero;
    logic is_subnormal;

    logic [7:0] subnormal_exp;
    logic [7:0] rounded_exp;

    logic [14:0] result_no_carry;
    logic [14:0] result_with_carry;
    logic [14:0] result_selected;

    assign sticky_pre = Temp_mant[1] | Temp_mant[0];

    assign norm_pre = Temp_mant[11] ?
                      {1'b0, Temp_mant[11:2], sticky_pre} :
                      Temp_mant;

    cla_8bit u_exp_pre_increment (
        .A    (Final_exp),
        .B    (8'd0),
        .Cin  (Temp_mant[11]),
        .Sum  (exp_pre[7:0]),
        .Cout (exp_pre[8])
    );
    assign sel_t1 = |norm_pre[10:3];
    assign mux_t1 = sel_t1 ?
                    norm_pre[10:3] :
                    {norm_pre[2:0], 5'b0};

    assign sel_t2 = |mux_t1[7:4];

    assign mux_t2 = sel_t2 ?
                    mux_t1[7:4] :
                    mux_t1[3:0];

    assign sel_t3 = |mux_t2[3:2];

    assign mux_t3 = sel_t3 ?
                    mux_t2[3:2] :
                    mux_t2[1:0];

    assign sel_t4 = mux_t3[1];

    assign lz_raw =
        ~{sel_t1, sel_t2, sel_t3, sel_t4};

    assign lz_valid = |norm_pre[10:0];

    assign leading_zeros = lz_valid ?
                           lz_raw :
                           4'd0;

    assign cmp_equal =
        ~(exp_pre[3:0] ^ leading_zeros);

    assign exp_gt_lz =
        exp_pre[8] |
        (|exp_pre[7:4]) |  (exp_pre[3] & ~leading_zeros[3]) | (cmp_equal[3] &
																					exp_pre[2] & ~leading_zeros[2]) |

        (cmp_equal[3] & cmp_equal[2] & exp_pre[1] & ~leading_zeros[1]) |

        (cmp_equal[3] & cmp_equal[2] & cmp_equal[1] & exp_pre[0] & ~leading_zeros[0]);

    assign exp_pre_nonzero = |exp_pre;

    cla_8bit u_exp_minus_one (
        .A    (Final_exp),
        .B    (8'hFF),
        .Cin  (Temp_mant[11]),
        .Sum  (exp_minus_one),
        .Cout ()
    );

    assign shift_limit = exp_pre_nonzero ?
                         exp_minus_one[3:0] :
                         4'd0;

    assign shift_left = exp_gt_lz ?
                        leading_zeros :
                        shift_limit;

    cla_8bit u_exp_minus_lz (
        .A    (exp_pre[7:0]),
        .B    (~{4'd0, leading_zeros}),
        .Cin  (1'b1),
        .Sum  (exp_minus_lz),
        .Cout ()
    );

    assign exp_norm[7:0] = exp_gt_lz ?
                           exp_minus_lz :
                           {7'd0, exp_pre_nonzero};

    assign exp_norm[8] =
        exp_pre[8] & (~|leading_zeros);

    sll16 u_norm_shift (
        .i_data    ({4'b0, norm_pre}),
        .i_shiftla ({6'b0, shift_left}),
        .o_data    (norm_shifted)
    );

    assign norm = norm_shifted[11:0];

    assign keep_mant  = norm[10:3];
    assign guard_bit  = norm[2];
    assign round_bit  = norm[1];
    assign sticky_bit = norm[0];

    assign increment =
        guard_bit &
        (round_bit | sticky_bit | keep_mant[0]);

    cla_8bit u_round_increment (
        .A    (keep_mant),
        .B    (8'd0),
        .Cin  (increment),
        .Sum  (rounded_sum),
        .Cout (rounded_cout)
    );

    cla_8bit u_exp_round_increment (
        .A    (exp_norm[7:0]),
        .B    (8'd0),
        .Cin  (1'b1),
        .Sum  (exp_after_round[7:0]),
        .Cout (exp_round_carry)
    );

    assign exp_after_round[8] =
        exp_norm[8] ^ exp_round_carry;

    assign exp_norm_saturated =
        exp_norm[8] | (&exp_norm[7:0]);

    assign exp_rounded_saturated =
        exp_after_round[8] |
        (&exp_after_round[7:0]);

    assign exp_norm_is_one =
        exp_norm[0] & (~|exp_norm[8:1]);

    assign norm_zero = ~|norm;

    assign is_subnormal =
        exp_norm_is_one & ~rounded_sum[7];

    assign subnormal_exp = is_subnormal ?
                           8'd0 :
                           exp_norm[7:0];

    assign result_no_carry = exp_norm_saturated ?
                             {8'hFF, 7'd0} :
                             {subnormal_exp,
                              rounded_sum[6:0]};

    assign rounded_exp = exp_rounded_saturated ?
                         8'hFF :
                         exp_after_round[7:0];

    assign result_with_carry =
        {rounded_exp, 7'd0};

    assign result_selected = rounded_cout ?
                             result_with_carry :
                             result_no_carry;

    assign {Result_exp, Result_frac} = norm_zero ?
                                      15'd0 :
                                      result_selected;

endmodule
