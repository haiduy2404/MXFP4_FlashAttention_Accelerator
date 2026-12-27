// Compares two scales and gives the shift needed to align them.
module compare_scale_score(
    input  logic [9:0] scale1,
    input  logic [9:0] scale2,

    output logic [9:0] shift_amount,
    output logic       greater_scale1,
    output logic       greater_scale2,
    output logic       equal
);

    logic [10:0] scale1_ext;
    logic [10:0] scale2_ext;
    logic [10:0] result;
    logic [10:0] result_xor;
    logic [10:0] result_abs;

    assign scale1_ext = {scale1[9], scale1};
    assign scale2_ext = {scale2[9], scale2};

    cla_adder #(.WIDTH(11)) u_scale_sub (
        .A   (scale1_ext),
        .B   (~scale2_ext),
        .Cin (1'b1),
        .Sum (result),
        .Cout()
    );

    assign result_xor = result ^ {11{result[10]}};

    cla_adder #(.WIDTH(11)) u_shift_amount (
        .A   (result_xor),
        .B   (11'b0),
        .Cin (result[10]),
        .Sum (result_abs),
        .Cout()
    );

    assign shift_amount = result_abs[9:0];

    assign equal          = ~|result;
    assign greater_scale1 = ~equal & ~result[10];
    assign greater_scale2 = result[10];

endmodule
