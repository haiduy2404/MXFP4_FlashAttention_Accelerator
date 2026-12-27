// Converts a signed 32-bit integer with a power-of-two scale to BF16.
// Four pipeline stages, round to nearest even.
module int32_to_bf16 (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        valid_in,
    input  logic [31:0] int_score_in,
    input  logic [9:0]  scale_in,
    output logic        valid_out,
    output logic [15:0] bf16_out
);
    logic        sign;
    logic [31:0] in_absvalue;
    logic        valid;
    logic [4:0]  leading_pos;
    logic [31:0] shifted;
    logic        shift_right;
    logic [4:0]  shift_amount;
    logic        round_bit;
    logic        sticky_bit;
    logic [15:0] bf16_comb;

    int32_abs u_abs (
        .in      (int_score_in),
        .sign    (sign),
        .abs_out (in_absvalue)
    );
    logic        s1_valid_r, s1_sign_r;
    logic [31:0] s1_abs_r;
    logic [9:0]  s1_scale_r;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1_valid_r <= 1'b0;
            s1_sign_r <= 1'b0;
            s1_abs_r <= 32'd0;
            s1_scale_r <= 10'd0;
        end else begin
            s1_valid_r <= valid_in;
            s1_sign_r <= sign;
            s1_abs_r <= in_absvalue;
            s1_scale_r <= scale_in;
        end
    end

    priority_encoder_32bit_tree u_lod (
        .in_abs      (s1_abs_r),
        .leading_pos (leading_pos),
        .valid       (valid)
    );
    logic        s2_valid_r, s2_nonzero_r, s2_sign_r;
    logic [31:0] s2_abs_r;
    logic [4:0]  s2_pos_r;
    logic [9:0]  s2_scale_r;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s2_valid_r <= 1'b0;
            s2_nonzero_r <= 1'b0;
            s2_sign_r <= 1'b0;
            s2_abs_r <= 32'd0;
            s2_pos_r <= 5'd0;
            s2_scale_r <= 10'd0;
        end else begin
            s2_valid_r <= s1_valid_r;
            s2_nonzero_r <= valid;
            s2_sign_r <= s1_sign_r;
            s2_abs_r <= s1_abs_r;
            s2_pos_r <= leading_pos;
            s2_scale_r <= s1_scale_r;
        end
    end

    bf16_normalize_shift u_normalize (
        .in_abs       (s2_abs_r),
        .leading_pos  (s2_pos_r),
        .shifted      (shifted),
        .shift_right  (shift_right),
        .shift_amount (shift_amount)
    );
    bf16_round_bits u_round (
        .in_abs       (s2_abs_r),
        .shift_right  (shift_right),
        .shift_amount (shift_amount),
        .round_bit    (round_bit),
        .sticky_bit   (sticky_bit)
    );
    logic        s3_valid_r, s3_nonzero_r, s3_sign_r;
    logic [31:0] s3_abs_r;
    logic [4:0]  s3_pos_r;
    logic [31:0] s3_shifted_r;
    logic        s3_round_r, s3_sticky_r;
    logic [9:0]  s3_scale_r;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s3_valid_r <= 1'b0;
            s3_nonzero_r <= 1'b0;
            s3_sign_r <= 1'b0;
            s3_abs_r <= 32'd0;
            s3_pos_r <= 5'd0;
            s3_shifted_r <= 32'd0;
            s3_round_r <= 1'b0;
            s3_sticky_r <= 1'b0;
            s3_scale_r <= 10'd0;
        end else begin
            s3_valid_r <= s2_valid_r;
            s3_nonzero_r <= s2_nonzero_r;
            s3_sign_r <= s2_sign_r;
            s3_abs_r <= s2_abs_r;
            s3_pos_r <= s2_pos_r;
            s3_shifted_r <= shifted;
            s3_round_r <= round_bit;
            s3_sticky_r <= sticky_bit;
            s3_scale_r <= s2_scale_r;
        end
    end

    bf16_finish u_finish (
        .sign         (s3_sign_r),
        .valid        (s3_nonzero_r),
        .scale_in     (s3_scale_r),
        .leading_pos  (s3_pos_r),
        .in_abs       (s3_abs_r),
        .shifted      (s3_shifted_r),
        .round_bit    (s3_round_r),
        .sticky_bit   (s3_sticky_r),
        .bf16_out     (bf16_comb)
    );
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_out <= 1'b0;
            bf16_out <= 16'd0;
        end else begin
            valid_out <= s3_valid_r;
            bf16_out <= bf16_comb;
        end
    end
endmodule

module int32_abs (
    input  logic [31:0] in,
    output logic        sign,
    output logic [31:0] abs_out
);

    logic [31:0] xor_in;
    logic        cout_unused;

    assign sign   = in[31];

    assign xor_in = in ^ {32{sign}};

    cla_32bit u_abs_add (
        .A    (xor_in),
        .B    (32'd0),
        .Cin  (sign),
        .Sum  (abs_out),
        .Cout (cout_unused)
    );

endmodule

module priority_encoder_32bit_tree (
    input  logic [31:0] in_abs,
    output logic [4:0]  leading_pos,
    output logic        valid
);

    logic        sel_t1;
    logic [15:0] mux_t1;

    assign sel_t1 = |in_abs[31:16];
    assign mux_t1 = sel_t1 ? in_abs[31:16] : in_abs[15:0];

    logic        sel_t2;
    logic [7:0]  mux_t2;
    assign sel_t2 = |mux_t1[15:8];
    assign mux_t2 = sel_t2 ? mux_t1[15:8] : mux_t1[7:0];

    logic        sel_t3;
    logic [3:0]  mux_t3;
    assign sel_t3 = |mux_t2[7:4];
    assign mux_t3 = sel_t3 ? mux_t2[7:4] : mux_t2[3:0];

    logic        sel_t4;
    logic [1:0]  mux_t4;
    assign sel_t4 = |mux_t3[3:2];
    assign mux_t4 = sel_t4 ? mux_t3[3:2] : mux_t3[1:0];

    logic        sel_t5;
    assign sel_t5 = mux_t4[1];

    assign leading_pos = {sel_t1, sel_t2, sel_t3, sel_t4, sel_t5};

    assign valid = |in_abs;

endmodule

module bf16_normalize_shift (
    input  logic [31:0] in_abs,
    input  logic [4:0]  leading_pos,

    output logic [31:0] shifted,
    output logic        shift_right,
    output logic [4:0]  shift_amount
);

    logic [7:0] leading_ext;
    logic [7:0] diff;

    logic       diff_sign;
    logic [7:0] diff_xor;
    logic [7:0] diff_abs;

    logic [31:0] shifted_left;
    logic [31:0] shifted_right;

    assign leading_ext = {3'd0, leading_pos};

    cla_8bit u_sub (
        .A    (leading_ext),
        .B    (~8'd7),
        .Cin  (1'b1),
        .Sum  (diff),
        .Cout ()
    );

    assign diff_sign   = diff[7];
    assign shift_right = ~diff_sign;

    assign diff_xor = diff ^ {8{diff_sign}};

    cla_8bit u_abs (
        .A    (diff_xor),
        .B    (8'd0),
        .Cin  (diff_sign),
        .Sum  (diff_abs),
        .Cout ()
    );

    assign shift_amount = diff_abs[4:0];

    sll32 u_shift_left (
        .i_data    (in_abs),
        .i_shiftla ({5'b0, shift_amount}),
        .o_data    (shifted_left)
    );

    srl32 u_shift_right (
        .i_data    (in_abs),
        .i_shiftla ({5'b0, shift_amount}),
        .o_data    (shifted_right)
    );

    assign shifted = shift_right ? shifted_right : shifted_left;

endmodule

module bf16_round_bits (
    input  logic [31:0] in_abs,
    input  logic        shift_right,
    input  logic [4:0]  shift_amount,

    output logic        round_bit,
    output logic        sticky_bit
);

    logic [31:0] round_shifted;
    logic [31:0] retained_mask;
    logic [31:0] discarded_mask;

    logic shift_nonzero;
    logic shift_over_limit;
    logic valid_shift;

    assign shift_nonzero = |shift_amount;

    assign shift_over_limit =
        shift_amount[4] &
        shift_amount[3] &
        (|shift_amount[2:0]);

    assign valid_shift =
        shift_right &
        shift_nonzero &
        ~shift_over_limit;

    srl32 u_round_shift (
        .i_data    ({in_abs[30:0], 1'b0}),
        .i_shiftla ({5'b0, shift_amount}),
        .o_data    (round_shifted)
    );

    assign round_bit =
        round_shifted[0] & valid_shift;

    sll32 u_sticky_mask (
        .i_data    (32'hFFFFFFFF),
        .i_shiftla ({5'b0, shift_amount}),
        .o_data    (retained_mask)
    );

    assign discarded_mask =
        {1'b0, ~retained_mask[31:1]};

    assign sticky_bit =
        (|(in_abs & discarded_mask)) &
        valid_shift;

endmodule

module bf16_finish (
    input  logic        sign,
    input  logic        valid,
    input  logic [4:0]  leading_pos,
    input  logic [31:0] in_abs,
    input  logic [31:0] shifted,
    input  logic        round_bit,
    input  logic        sticky_bit,
    input  logic [9:0]  scale_in,

    output logic [15:0] bf16_out
);

    logic [7:0]  leading_ext, exponent_raw_8;
    logic [11:0] exponent_raw_12, scale_signed_12;
    logic [11:0] exponent_scaled, exponent_rounded;

    logic [7:0]  mantissa_8;
    logic        round_up;
    logic [8:0]  mantissa_rounded;

    logic [11:0] sub_shift_signed, sub_shift_abs;

    logic        sub_left_valid;
    logic        sub_right_valid;
    logic        sub_shift_is_32;

    logic [5:0]  sub_right_amount;

    logic [31:0] sub_shifted_left;
    logic [31:0] sub_shifted_right;
    logic [31:0] sub_round_shifted;
    logic [31:0] sub_retained_mask;
    logic [31:0] sub_discarded_mask;

    logic [7:0]  sub_mantissa_8;
    logic        sub_round_bit;
    logic        sub_sticky_bit;
    logic        sub_round_up;
    logic [8:0]  sub_rounded;

    logic exponent_nonpositive;
    logic exponent_overflow;

    logic [14:0] normal_result;
    logic [14:0] subnormal_result;
    logic [14:0] selected_result;

    assign leading_ext = {3'b000, leading_pos};

    cla_8bit add_exp (
        .A    (leading_ext),
        .B    (8'd124),
        .Cin  (1'b0),
        .Sum  (exponent_raw_8),
        .Cout ()
    );

    assign exponent_raw_12 =
        {4'b0000, exponent_raw_8};

    assign scale_signed_12 =
        {{2{scale_in[9]}}, scale_in};

    cla_adder #(.WIDTH(12)) add_scale (
        .A    (exponent_raw_12),
        .B    (scale_signed_12),
        .Cin  (1'b0),
        .Sum  (exponent_scaled),
        .Cout ()
    );

    assign mantissa_8 = shifted[7:0];

    assign round_up =
        round_bit & (sticky_bit | mantissa_8[0]);

    cla_adder #(.WIDTH(9)) add_round (
        .A    ({1'b0, mantissa_8}),
        .B    (9'd0),
        .Cin  (round_up),
        .Sum  (mantissa_rounded),
        .Cout ()
    );

    cla_adder #(.WIDTH(12)) u_exponent_round (
        .A    (exponent_scaled),
        .B    (12'd0),
        .Cin  (mantissa_rounded[8]),
        .Sum  (exponent_rounded),
        .Cout ()
    );

    cla_adder #(.WIDTH(12)) u_sub_shift_scale (
        .A    (scale_signed_12),
        .B    (12'd130),
        .Cin  (1'b0),
        .Sum  (sub_shift_signed),
        .Cout ()
    );

    cla_adder #(.WIDTH(12)) u_sub_shift_negate (
        .A    (~sub_shift_signed),
        .B    (12'd0),
        .Cin  (1'b1),
        .Sum  (sub_shift_abs),
        .Cout ()
    );

    assign sub_left_valid =
        ~|sub_shift_signed[11:5];

    assign sub_shift_is_32 =
        (~|sub_shift_abs[11:6]) &
        sub_shift_abs[5] &
        (~|sub_shift_abs[4:0]);

    assign sub_right_valid =
        sub_shift_signed[11] &
        ((~|sub_shift_abs[11:5]) | sub_shift_is_32);

    assign sub_right_amount =
        sub_right_valid ? sub_shift_abs[5:0] : 6'd0;

    sll32 u_sub_shift_left (
        .i_data    (in_abs),
        .i_shiftla ({5'b0, sub_shift_signed[4:0]}),
        .o_data    (sub_shifted_left)
    );

    srl32 u_sub_shift_right (
        .i_data    (in_abs),
        .i_shiftla ({4'b0, sub_right_amount}),
        .o_data    (sub_shifted_right)
    );

    assign sub_mantissa_8 =
        sub_left_valid ? sub_shifted_left[7:0] :
        (sub_right_valid ? sub_shifted_right[7:0] :
                           8'd0);

    srl32 u_sub_round_shift (
        .i_data    ({in_abs[30:0], 1'b0}),
        .i_shiftla ({4'b0, sub_right_amount}),
        .o_data    (sub_round_shifted)
    );

    assign sub_round_bit =
        sub_right_valid &
        (sub_shift_is_32 ?
         in_abs[31] : sub_round_shifted[0]);

    sll32 u_sub_sticky_mask (
        .i_data    (32'hFFFFFFFF),
        .i_shiftla ({4'b0, sub_right_amount}),
        .o_data    (sub_retained_mask)
    );

    assign sub_discarded_mask =
        {1'b0, ~sub_retained_mask[31:1]};

    assign sub_sticky_bit =
        sub_right_valid &
        (|(in_abs & sub_discarded_mask));

    assign sub_round_up =
        sub_round_bit &
        (sub_sticky_bit | sub_mantissa_8[0]);

    cla_adder #(.WIDTH(9)) add_subnormal_round (
        .A    ({1'b0, sub_mantissa_8}),
        .B    (9'd0),
        .Cin  (sub_round_up),
        .Sum  (sub_rounded),
        .Cout ()
    );

    assign exponent_nonpositive =
        exponent_scaled[11] | (~|exponent_scaled);

    assign exponent_overflow =
        ~exponent_rounded[11] &
        ((|exponent_rounded[10:8]) |
         (&exponent_rounded[7:0]));

    assign normal_result =
        exponent_overflow ?
        {8'hFF, 7'd0} :
        {exponent_rounded[7:0], mantissa_rounded[6:0]};

    assign subnormal_result =
        sub_rounded[7] ?
        {8'h01, 7'd0} :
        {8'h00, sub_rounded[6:0]};

    assign selected_result =
        exponent_nonpositive ?
        subnormal_result :
        normal_result;

    assign bf16_out =
        valid ? {sign, selected_result} : 16'h0000;
endmodule
