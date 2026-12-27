// Finds the common scale of a score and the row maximum.
module softmax_scale_compare (
    input logic [9:0] score_scale_r, max_scale_r,
    output logic [9:0] shift_amount, common_scale,
    output logic scale_score_gt, scale_max_gt,
    output logic [11:0] exponent_distance
);
    logic scales_equal;
    logic [11:0] score_scale_ext, max_scale_ext, exponent_diff, exponent_diff_xor;
    compare_scale_score u_scale_compare (
        .scale1(score_scale_r), .scale2(max_scale_r),
        .shift_amount(shift_amount),
        .greater_scale1(scale_score_gt),
        .greater_scale2(scale_max_gt),
        .equal(scales_equal)
    );
    assign common_scale = scale_score_gt ? max_scale_r : score_scale_r;
    assign score_scale_ext = {{2{score_scale_r[9]}}, score_scale_r};
    assign max_scale_ext   = {{2{max_scale_r[9]}}, max_scale_r};

    cla_adder #(.WIDTH(12)) u_exponent_diff (
        .A   (score_scale_ext),
        .B   (~max_scale_ext),
        .Cin (1'b1),
        .Sum (exponent_diff),
        .Cout()
    );

    assign exponent_diff_xor = exponent_diff ^ {12{exponent_diff[11]}};

    cla_adder #(.WIDTH(12)) u_exponent_abs (
        .A   (exponent_diff_xor),
        .B   (12'b0),
        .Cin (exponent_diff[11]),
        .Sum (exponent_distance),
        .Cout()
    );
endmodule

// Aligns a score and the row maximum, and flags bits lost by the shift.
module softmax_score_align (
    input logic [31:0] score_raw_r, max_raw_r,
    input logic [9:0] shift_amount_r,
    input logic scale_score_gt_r, scale_max_gt_r,
    input logic [11:0] exponent_distance_r,
    output logic [31:0] score_aligned, max_aligned,
    output logic score_gt_max, scores_equal, shift_bad
);
    logic [31:0] score_shifted, max_shifted, score_restored, max_restored;
    sll32 u_shift_score (
        .i_data(score_raw_r), .i_shiftla(shift_amount_r),
        .o_data(score_shifted)
    );
    sll32 u_shift_max (
        .i_data(max_raw_r), .i_shiftla(shift_amount_r),
        .o_data(max_shifted)
    );
    assign score_aligned = scale_score_gt_r ? score_shifted : score_raw_r;
    assign max_aligned   = scale_max_gt_r ? max_shifted : max_raw_r;
	 comparator #(.WIDTH(32)) u_score_cmp (
		 .i_a       (score_aligned),
		 .i_b       (max_aligned),
		 .i_unsigned(1'b0),

		 .o_greater (score_gt_max),
		 .o_less    (),
		 .o_equal   (scores_equal)
	 );
    sra32 u_restore_score (
        .i_data    (score_shifted),
        .i_shiftla (shift_amount_r),
        .o_data    (score_restored)
    );

    sra32 u_restore_max (
        .i_data    (max_shifted),
        .i_shiftla (shift_amount_r),
        .o_data    (max_restored)
    );

    assign shift_bad = (|exponent_distance_r[11:5]) ||
                       (exponent_distance_r != {2'b00, shift_amount_r}) ||
                       (scale_score_gt_r && (score_restored != score_raw_r)) ||
                       (scale_max_gt_r   && (max_restored   != max_raw_r));
endmodule
