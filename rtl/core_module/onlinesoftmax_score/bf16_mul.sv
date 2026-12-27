// BF16 multiplier with an 8x8 Wallace tree. Subnormals are treated as zero.
module bf16_mul (
    input  logic [15:0] a,
    input  logic [15:0] b,
    output logic [15:0] y
);

    logic        sign_a, sign_b, sign_y;
    logic [7:0]  exp_a, exp_b;
    logic [6:0]  frac_a, frac_b;
    logic        a_zero, b_zero;
    logic [7:0]  mant_a, mant_b;
    logic [15:0] mant_mul;
    logic [8:0]  exp_ab;
    logic [9:0]  exp_norm;
    logic [6:0]  keep_frac, frac_y;
    logic        guard_bit, sticky_bit;
    logic        round_up, ftz_promote, round_inc, round_carry;
    logic        norm_inc;
    logic        underflow, overflow, result_zero;
    logic [15:0] normal_y, overflow_y;

    assign sign_a = a[15];
    assign exp_a  = a[14:7];
    assign frac_a = a[6:0];
    assign sign_b = b[15];
    assign exp_b  = b[14:7];
    assign frac_b = b[6:0];
    assign sign_y = sign_a ^ sign_b;

    assign a_zero = ~|exp_a;
    assign b_zero = ~|exp_b;
    assign mant_a = {1'b1, frac_a};
    assign mant_b = {1'b1, frac_b};

    unsigned_wallace8 u_mant_mul (
        .A (mant_a),
        .B (mant_b),
        .P (mant_mul)
    );

    cla_8bit u_exp_add (
        .A    (exp_a),
        .B    (exp_b),
        .Cin  (1'b0),
        .Sum  (exp_ab[7:0]),
        .Cout (exp_ab[8])
    );

    assign keep_frac = mant_mul[15] ? mant_mul[14:8] : mant_mul[13:7];
    assign guard_bit = mant_mul[15] ? mant_mul[7] : mant_mul[6];
    assign sticky_bit = (|mant_mul[5:0]) | (mant_mul[15] & mant_mul[6]);
    assign round_up = guard_bit & (sticky_bit | keep_frac[0]);

    assign ftz_promote = (~|exp_ab[8:7]) & (&exp_ab[6:0]) &
                         (~mant_mul[15]) & (&keep_frac);
    assign round_inc = round_up | ftz_promote;

    cla_adder #(.WIDTH(7)) u_frac_round (
        .A    (keep_frac),
        .B    (7'd0),
        .Cin  (round_inc),
        .Sum  (frac_y),
        .Cout (round_carry)
    );

    assign norm_inc = mant_mul[15] | round_carry;

    cla_adder #(.WIDTH(10)) u_exp_bias_norm (
        .A    ({1'b0, exp_ab}),
        .B    (10'h381),
        .Cin  (norm_inc),
        .Sum  (exp_norm),
        .Cout ()
    );

    assign underflow = exp_norm[9] | (~|exp_norm);
    assign overflow  = (~exp_norm[9]) & (exp_norm[8] | (&exp_norm[7:0]));
    assign result_zero = a_zero | b_zero | underflow;

    assign normal_y   = {sign_y, exp_norm[7:0], frac_y};
    assign overflow_y = {sign_y, 8'hFF, 7'd0};
    assign y = result_zero ? 16'h0000 : (overflow ? overflow_y : normal_y);

endmodule

module unsigned_wallace8 (
    input  logic [7:0]  A,
    input  logic [7:0]  B,
    output logic [15:0] P
);

    logic p00, p01, p02, p03, p04, p05, p06, p07;
    logic p10, p11, p12, p13, p14, p15, p16, p17;
    logic p20, p21, p22, p23, p24, p25, p26, p27;
    logic p30, p31, p32, p33, p34, p35, p36, p37;
    logic p40, p41, p42, p43, p44, p45, p46, p47;
    logic p50, p51, p52, p53, p54, p55, p56, p57;
    logic p60, p61, p62, p63, p64, p65, p66, p67;
    logic p70, p71, p72, p73, p74, p75, p76, p77;

	 logic s01, s02, s03, s04, s05, s06, s07, s08, s09, s10;
	 logic s11, s12, s13, s14, s15, s16, s17, s18, s19, s20;
	 logic s21, s22, s23, s24, s25, s26, s27, s28, s29, s30;
	 logic s31, s32, s33, s34, s35, s36, s37, s38, s39, s40;
	 logic s41, s42, s43, s44, s45, s46, s47, s48, s49, s50;
	 logic s51, s52, s53;

	 logic c01, c02, c03, c04, c05, c06, c07, c08, c09, c10;
	 logic c11, c12, c13, c14, c15, c16, c17, c18, c19, c20;
	 logic c21, c22, c23, c24, c25, c26, c27, c28, c29, c30;
	 logic c31, c32, c33, c34, c35, c36, c37, c38, c39, c40;
	 logic c41, c42, c43, c44, c45, c46, c47, c48, c49, c50;
	 logic c51, c52, c53;

    assign p00 = A[0] & B[0];
    assign p01 = A[0] & B[1];
    assign p02 = A[0] & B[2];
    assign p03 = A[0] & B[3];
    assign p04 = A[0] & B[4];
    assign p05 = A[0] & B[5];
    assign p06 = A[0] & B[6];
    assign p07 = A[0] & B[7];

    assign p10 = A[1] & B[0];
    assign p11 = A[1] & B[1];
    assign p12 = A[1] & B[2];
    assign p13 = A[1] & B[3];
    assign p14 = A[1] & B[4];
    assign p15 = A[1] & B[5];
    assign p16 = A[1] & B[6];
    assign p17 = A[1] & B[7];

    assign p20 = A[2] & B[0];
    assign p21 = A[2] & B[1];
    assign p22 = A[2] & B[2];
    assign p23 = A[2] & B[3];
    assign p24 = A[2] & B[4];
    assign p25 = A[2] & B[5];
    assign p26 = A[2] & B[6];
    assign p27 = A[2] & B[7];

    assign p30 = A[3] & B[0];
    assign p31 = A[3] & B[1];
    assign p32 = A[3] & B[2];
    assign p33 = A[3] & B[3];
    assign p34 = A[3] & B[4];
    assign p35 = A[3] & B[5];
    assign p36 = A[3] & B[6];
    assign p37 = A[3] & B[7];

    assign p40 = A[4] & B[0];
    assign p41 = A[4] & B[1];
    assign p42 = A[4] & B[2];
    assign p43 = A[4] & B[3];
    assign p44 = A[4] & B[4];
    assign p45 = A[4] & B[5];
    assign p46 = A[4] & B[6];
    assign p47 = A[4] & B[7];

    assign p50 = A[5] & B[0];
    assign p51 = A[5] & B[1];
    assign p52 = A[5] & B[2];
    assign p53 = A[5] & B[3];
    assign p54 = A[5] & B[4];
    assign p55 = A[5] & B[5];
    assign p56 = A[5] & B[6];
    assign p57 = A[5] & B[7];

    assign p60 = A[6] & B[0];
    assign p61 = A[6] & B[1];
    assign p62 = A[6] & B[2];
    assign p63 = A[6] & B[3];
    assign p64 = A[6] & B[4];
    assign p65 = A[6] & B[5];
    assign p66 = A[6] & B[6];
    assign p67 = A[6] & B[7];

    assign p70 = A[7] & B[0];
    assign p71 = A[7] & B[1];
    assign p72 = A[7] & B[2];
    assign p73 = A[7] & B[3];
    assign p74 = A[7] & B[4];
    assign p75 = A[7] & B[5];
    assign p76 = A[7] & B[6];
    assign p77 = A[7] & B[7];

	 fa u1(.a(p01),   .b(p10), .cin(1'b0), .s(s01), .cout(c01));
	 fa u2(.a(p02),   .b(p11), .cin(p20) , .s(s02), .cout(c02));
	 fa u3(.a(p03),   .b(p12), .cin(p21) , .s(s03), .cout(c03));
	 fa u4(.a(p04),   .b(p13), .cin(p22) , .s(s04), .cout(c04));
	 fa u5(.a(p05),   .b(p14), .cin(p23) , .s(s06), .cout(c06));
	 fa u6(.a(p06),   .b(p15), .cin(p24) , .s(s08), .cout(c08));
	 fa u7(.a(p07),   .b(p16), .cin(p25) , .s(s10), .cout(c10));
	 fa u8(.a(1'b0),  .b(p17), .cin(p26),  .s(s12), .cout(c12));

	 fa u9(.a(p31),   .b(p40), .cin(1'b0), .s(s05), .cout(c05));
	 fa u10(.a(p32),  .b(p41), .cin(p50) ,  .s(s07), .cout(c07));
	 fa u11(.a(p33),  .b(p42), .cin(p51) ,  .s(s09), .cout(c09));
	 fa u12(.a(p34),  .b(p43), .cin(p52) ,  .s(s11), .cout(c11));
	 fa u13(.a(p35),  .b(p44), .cin(p53) ,  .s(s13), .cout(c13));
	 fa u14(.a(p36),  .b(p45), .cin(p54) ,  .s(s14), .cout(c14));
	 fa u15(.a(p37),  .b(p46), .cin(p55) ,  .s(s15), .cout(c15));
	 fa u16(.a(1'b0), .b(p47), .cin(p56) ,  .s(s16),  .cout(c16));

	 fa u17(.a(s02),   .b(c01), .cin(1'b0),   .s(s17),  .cout(c17));
	 fa u18(.a(s03),   .b(c02), .cin(p30) ,   .s(s18),  .cout(c18));
	 fa u19(.a(s04),   .b(s05), .cin(c03) ,   .s(s19),  .cout(c19));
	 fa u20(.a(s06),   .b(s07), .cin(c04) ,   .s(s20),  .cout(c20));
	 fa u21(.a(s08),   .b(s09), .cin(c06) ,   .s(s21),  .cout(c21));
	 fa u22(.a(c07),   .b(p60), .cin(1'b0),   .s(s22),  .cout(c22));
	 fa u23(.a(s10),   .b(s11), .cin(c08) ,   .s(s23),  .cout(c23));
	 fa u24(.a(c09),   .b(p61), .cin(p70) ,   .s(s24),  .cout(c24));
	 fa u25(.a(s12),   .b(s13), .cin(c10) ,   .s(s25),  .cout(c25));
	 fa u26(.a(c11),   .b(p62), .cin(p71) ,   .s(s26),  .cout(c26));
	 fa u27(.a(p27),   .b(s14), .cin(c12) ,   .s(s27),  .cout(c27));
	 fa u28(.a(c13),   .b(p63), .cin(p72) ,   .s(s28),  .cout(c28));
	 fa u29(.a(c14),   .b(p64), .cin(p73) ,   .s(s29),  .cout(c29));
	 fa u30(.a(c15),   .b(p65), .cin(p74) ,   .s(s30),  .cout(c30));
	 fa u31(.a(c16),   .b(p66), .cin(p75) ,   .s(s31),  .cout(c31));
	 fa u32(.a(1'b0),  .b(p67), .cin(p76) ,   .s(s32),  .cout(c32));

	 fa u33(.a(s18),  .b(c17) , .cin(1'b0),   .s(s33),  .cout(c33));
	 fa u34(.a(s19),  .b(c18) , .cin(1'b0),   .s(s34),  .cout(c34));
	 fa u35(.a(s20),  .b(c19) , .cin(c05) ,   .s(s35),  .cout(c35));
	 fa u36(.a(s21),  .b(s22) , .cin(c20) ,   .s(s36),  .cout(c36));
	 fa u37(.a(s23),  .b(s24) , .cin(c21) ,   .s(s37),  .cout(c37));
	 fa u38(.a(s25),  .b(s26) , .cin(c23) ,   .s(s38),  .cout(c38));
	 fa u39(.a(s27),  .b(s28) , .cin(c25) ,   .s(s39),  .cout(c39));
	 fa u40(.a(s15),  .b(s29) , .cin(c27) ,   .s(s40),  .cout(c40));
	 fa u41(.a(s16),  .b(1'b0), .cin(s30) ,   .s(s41),  .cout(c41));
	 fa u42(.a(p57),  .b(1'b0), .cin(s31) ,   .s(s42),  .cout(c42));

	 fa u43(.a(s34),  .b(c33), .cin(1'b0) ,  .s(s43),  .cout(c43));
	 fa u44(.a(s35),  .b(c34), .cin(1'b0) ,  .s(s44),  .cout(c44));
	 fa u45(.a(s36),  .b(c35), .cin(1'b0) ,  .s(s45),  .cout(c45));
	 fa u46(.a(s37),  .b(c36), .cin(c22) ,   .s(s46),  .cout(c46));
	 fa u47(.a(s38),  .b(c37), .cin(c24) ,   .s(s47),  .cout(c47));
	 fa u48(.a(s39),  .b(c38), .cin(c26) ,   .s(s48),  .cout(c48));
	 fa u49(.a(s40),  .b(c39), .cin(c28) ,   .s(s49),  .cout(c49));
	 fa u50(.a(s41),  .b(c40), .cin(c29) ,   .s(s50),  .cout(c50));
	 fa u51(.a(s42),  .b(c41), .cin(c30) ,   .s(s51),  .cout(c51));
	 fa u52(.a(s32),  .b(c42), .cin(c31) ,   .s(s52),  .cout(c52));
	 fa u53(.a(1'b0), .b(p77), .cin(c32) ,   .s(s53),  .cout(c53));

	 logic [15:0] row1;
	 logic [15:0] row2;

	 assign row1[0]  = p00;
	 assign row1[1]  = s01;
	 assign row1[2]  = s17;
	 assign row1[3]  = s33;
	 assign row1[4]  = s43;
	 assign row1[5]  = s44;
	 assign row1[6]  = s45;
	 assign row1[7]  = s46;
	 assign row1[8]  = s47;
	 assign row1[9]  = s48;
	 assign row1[10] = s49;
	 assign row1[11] = s50;
	 assign row1[12] = s51;
	 assign row1[13] = s52;
	 assign row1[14] = s53;
	 assign row1[15] = 1'b0;

	 assign row2[0]  = 1'b0;
	 assign row2[1]  = 1'b0;
	 assign row2[2]  = 1'b0;
	 assign row2[3]  = 1'b0;
	 assign row2[4]  = 1'b0;
	 assign row2[5]  = c43;
	 assign row2[6]  = c44;
	 assign row2[7]  = c45;
	 assign row2[8]  = c46;
	 assign row2[9]  = c47;
	 assign row2[10] = c48;
	 assign row2[11] = c49;
	 assign row2[12] = c50;
	 assign row2[13] = c51;
	 assign row2[14] = c52;
	 assign row2[15] = c53;

    cla_16bit u_final_add (
        .A    (row1),
        .B    (row2),
        .Cin  (1'b0),
        .Sum  (P),
        .Cout ()
    );

endmodule
