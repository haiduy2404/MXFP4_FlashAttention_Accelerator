// Converts 64 MXFP4 elements of V (two blocks, two scales) to BF16.
module mxfp4_to_bf16 (
    input  logic [255:0]  v_data_i,
    input  logic [15:0]   v_scale_i,
    output logic [1023:0] v_bf16_o
);

    genvar j;

    generate
        for (j = 0; j < 32; j = j + 1) begin : GEN_V_BF16

            e2m1_to_bf16 u_block0 (
                .e2m1_i (v_data_i[j*4 +: 4]),
                .e8m0_i (v_scale_i[7:0]),
                .bf16_o (v_bf16_o[j*16 +: 16])
            );

            e2m1_to_bf16 u_block1 (
                .e2m1_i (v_data_i[(j+32)*4 +: 4]),
                .e8m0_i (v_scale_i[15:8]),
                .bf16_o (v_bf16_o[(j+32)*16 +: 16])
            );

        end
    endgenerate

endmodule

module e2m1_to_bf16 (
    input  logic [3:0]  e2m1_i,
    input  logic [7:0]  e8m0_i,
    output logic [15:0] bf16_o
);

    logic [9:0] exp_offset;
    logic [9:0] biased_exp;
    logic [6:0] fraction;

    logic [2:0] a;
    logic neg_exp;

    logic is_zero, is_nan;
    logic exp_underflow, exp_overflow;

    logic [15:0] bf16_normal;
    logic [15:0] bf16_zero;
    logic [15:0] bf16_inf;
    logic [15:0] bf16_nan;

    logic [15:0] mux_overflow;
    logic [15:0] mux_underflow;
    logic [15:0] mux_nan;

    assign a = e2m1_i[2:0];

    assign neg_exp = ~a[2] & ~a[1] & a[0];

    assign exp_offset[9:2] = {8{neg_exp}};

    assign exp_offset[1] =
        neg_exp | (a[2] & a[1]);

    assign exp_offset[0] =
        neg_exp | (a[2] & ~a[1]);

    assign fraction[6] =
        a[0] & (a[2] | a[1]);

    assign fraction[5:0] = 6'b0;

    cla_adder #(.WIDTH(10)) u_exp_add (
        .A   ({2'b0, e8m0_i}),
        .B   (exp_offset),
        .Cin (1'b0),
        .Sum (biased_exp),
        .Cout()
    );

    assign is_zero = ~|e2m1_i[2:0];

    assign is_nan = &e8m0_i;

    assign exp_underflow =
        biased_exp[9] | (~|biased_exp);

    assign exp_overflow =
        ~biased_exp[9] &
        (biased_exp[8] | (&biased_exp[7:0]));

    assign bf16_normal =
        {e2m1_i[3], biased_exp[7:0], fraction};

    assign bf16_zero =
        {e2m1_i[3], 15'd0};

    assign bf16_inf =
        {e2m1_i[3], 8'hFF, 7'd0};

    assign bf16_nan =
        {e2m1_i[3], 8'hFF, 7'h40};

    assign mux_overflow =
        exp_overflow ? bf16_inf : bf16_normal;

    assign mux_underflow =
        exp_underflow ? bf16_zero : mux_overflow;

    assign mux_nan =
        is_nan ? bf16_nan : mux_underflow;

    assign bf16_o =
        is_zero ? bf16_zero : mux_nan;

endmodule
