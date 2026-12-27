// Compares A and B by subtraction, signed or unsigned.
module comparator #(
    parameter WIDTH = 32
)(
    input  logic [WIDTH-1:0] i_a,
    input  logic [WIDTH-1:0] i_b,
    input  logic             i_unsigned,

    output logic             o_greater,
    output logic             o_less,
    output logic             o_equal
);

    logic sign_a;
    logic sign_b;
    logic different_sign;

    logic [WIDTH-1:0] xor_b;
    logic             cout;

    logic less_signed;
    logic less_unsigned;

    assign sign_a = i_a[WIDTH-1];
    assign sign_b = i_b[WIDTH-1];

    assign different_sign = sign_a ^ sign_b;

    assign xor_b = ~i_b;

    cla_adder #(.WIDTH(WIDTH)) u_sub (
        .A   (i_a),
        .B   (xor_b),
        .Cin (1'b1),
        .Sum (),
        .Cout(cout)
    );

    assign less_unsigned = ~cout;

    assign less_signed = different_sign ?
                         sign_a : ~cout;

    assign o_less = i_unsigned ?
                    less_unsigned : less_signed;

    assign o_equal = ~|(i_a ^ i_b);

    assign o_greater = ~(o_less | o_equal);

endmodule
