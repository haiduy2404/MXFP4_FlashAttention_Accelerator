// Adds the scores of Q1 and Q2, the two parts of one Query.
// The score with the larger scale is shifted left before adding.
module dual_qk_score_add (
    input  logic [31:0] raw1_i,
    input  logic [9:0]  scale1_i,
    input  logic [31:0] raw2_i,
    input  logic [9:0]  scale2_i,
    output logic [31:0] raw_o,
    output logic [9:0]  scale_o,
    output logic        overflow_o,
    output logic [9:0]  exponent_gap_o
);
    logic [10:0] exp1_ext, exp2_ext;
    logic [10:0] exp_diff12, exp_diff21, gap_ext;
    logic        shift_a, shift_b, gap_exceeded;
    logic [63:0] raw1_ext, raw2_ext;
    logic [63:0] a_shifted, b_shifted;
    logic [63:0] a_ext, b_ext, total_ext;
    logic        overflow_sum;

    assign exp1_ext = {scale1_i[9], scale1_i};
    assign exp2_ext = {scale2_i[9], scale2_i};

    cla_adder #(.WIDTH(11)) u_exp_diff12 (
        .A   (exp1_ext),
        .B   (~exp2_ext),
        .Cin (1'b1),
        .Sum (exp_diff12),
        .Cout()
    );

    cla_adder #(.WIDTH(11)) u_exp_diff21 (
        .A   (exp2_ext),
        .B   (~exp1_ext),
        .Cin (1'b1),
        .Sum (exp_diff21),
        .Cout()
    );

    assign shift_a = exp_diff21[10];
    assign shift_b = exp_diff12[10];
    assign scale_o = shift_a ? scale2_i : scale1_i;

    assign gap_ext = shift_b ? exp_diff21 : exp_diff12;
    assign exponent_gap_o = gap_ext[9:0];

    assign gap_exceeded = (|exp_diff12[10:5]) &
                          (|exp_diff21[10:5]);

    assign raw1_ext = {{32{raw1_i[31]}}, raw1_i};
    assign raw2_ext = {{32{raw2_i[31]}}, raw2_i};

    sll64 u_shift_a (
        .i_data    (raw1_ext),
        .i_shiftla ({5'b0, exp_diff12[4:0]}),
        .o_data    (a_shifted)
    );

    sll64 u_shift_b (
        .i_data    (raw2_ext),
        .i_shiftla ({5'b0, exp_diff21[4:0]}),
        .o_data    (b_shifted)
    );

    assign a_ext = (!gap_exceeded && shift_a) ? a_shifted : raw1_ext;
    assign b_ext = (!gap_exceeded && shift_b) ? b_shifted : raw2_ext;

    cla_adder #(.WIDTH(64)) u_score_add (
        .A   (a_ext),
        .B   (b_ext),
        .Cin (1'b0),
        .Sum (total_ext),
        .Cout()
    );

    assign overflow_sum = |(total_ext[63:32] ^ {32{total_ext[31]}});
    assign overflow_o = gap_exceeded | overflow_sum;
    assign raw_o = overflow_o ? 32'b0 : total_ext[31:0];

endmodule
