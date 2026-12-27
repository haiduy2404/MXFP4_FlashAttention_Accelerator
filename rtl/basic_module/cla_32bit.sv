// 32-bit carry-lookahead adder built from eight 4-bit blocks.
module cla_32bit (
    input  logic [31:0] A,
    input  logic [31:0] B,
    input  logic        Cin,
    output logic [31:0] Sum,
    output logic        Cout
);

    logic [7:0] P_block;
    logic [7:0] G_block;
    logic [7:0] C_lookahead;

    assign C_lookahead[0] = Cin;

    genvar i;

    generate
        for (i = 0; i < 8; i = i + 1) begin : CLA_BLOCK
            cla_4bit cla_inst (
                .a       (A[4*i +: 4]),
                .b       (B[4*i +: 4]),
                .cin     (C_lookahead[i]),
                .sum     (Sum[4*i +: 4]),
                .p_group (P_block[i]),
                .g_group (G_block[i])
            );
        end
    endgenerate

    assign C_lookahead[1] =
        G_block[0] |
        (P_block[0] & Cin);

    assign C_lookahead[2] =
        G_block[1] |
        (P_block[1] & G_block[0]) |
        (P_block[1] & P_block[0] & Cin);

    assign C_lookahead[3] =
        G_block[2] |
        (P_block[2] & G_block[1]) |
        (P_block[2] & P_block[1] & G_block[0]) |
        (P_block[2] & P_block[1] & P_block[0] & Cin);

    assign C_lookahead[4] =
        G_block[3] |
        (P_block[3] & G_block[2]) |
        (P_block[3] & P_block[2] & G_block[1]) |
        (P_block[3] & P_block[2] & P_block[1] & G_block[0]) |
        (P_block[3] & P_block[2] & P_block[1] & P_block[0] & Cin);

    assign C_lookahead[5] =
        G_block[4] |
        (P_block[4] & G_block[3]) |
        (P_block[4] & P_block[3] & G_block[2]) |
        (P_block[4] & P_block[3] & P_block[2] & G_block[1]) |
        (P_block[4] & P_block[3] & P_block[2] & P_block[1] & G_block[0]) |
        (P_block[4] & P_block[3] & P_block[2] & P_block[1] & P_block[0] & Cin);

    assign C_lookahead[6] =
        G_block[5] |
        (P_block[5] & G_block[4]) |
        (P_block[5] & P_block[4] & G_block[3]) |
        (P_block[5] & P_block[4] & P_block[3] & G_block[2]) |
        (P_block[5] & P_block[4] & P_block[3] & P_block[2] & G_block[1]) |
        (P_block[5] & P_block[4] & P_block[3] & P_block[2] & P_block[1] & G_block[0]) |
        (P_block[5] & P_block[4] & P_block[3] & P_block[2] & P_block[1] & P_block[0] & Cin);

    assign C_lookahead[7] =
        G_block[6] |
        (P_block[6] & G_block[5]) |
        (P_block[6] & P_block[5] & G_block[4]) |
        (P_block[6] & P_block[5] & P_block[4] & G_block[3]) |
        (P_block[6] & P_block[5] & P_block[4] & P_block[3] & G_block[2]) |
        (P_block[6] & P_block[5] & P_block[4] & P_block[3] & P_block[2] & G_block[1]) |
        (P_block[6] & P_block[5] & P_block[4] & P_block[3] & P_block[2] & P_block[1] & G_block[0]) |
        (P_block[6] & P_block[5] & P_block[4] & P_block[3] & P_block[2] & P_block[1] & P_block[0] & Cin);

    assign Cout =
        G_block[7] |
        (P_block[7] & G_block[6]) |
        (P_block[7] & P_block[6] & G_block[5]) |
        (P_block[7] & P_block[6] & P_block[5] & G_block[4]) |
        (P_block[7] & P_block[6] & P_block[5] & P_block[4] & G_block[3]) |
        (P_block[7] & P_block[6] & P_block[5] & P_block[4] & P_block[3] & G_block[2]) |
        (P_block[7] & P_block[6] & P_block[5] & P_block[4] & P_block[3] & P_block[2] & G_block[1]) |
        (P_block[7] & P_block[6] & P_block[5] & P_block[4] & P_block[3] & P_block[2] & P_block[1] & G_block[0]) |
        (P_block[7] & P_block[6] & P_block[5] & P_block[4] & P_block[3] & P_block[2] & P_block[1] & P_block[0] & Cin);

endmodule

module cla_16bit (
    input  logic [15:0] A,
    input  logic [15:0] B,
    input  logic        Cin,
    output logic [15:0] Sum,
    output logic        Cout
);

    logic [3:0] P_block;
    logic [3:0] G_block;
    logic [3:0] C_lookahead;

    assign C_lookahead[0] = Cin;

    cla_4bit cla0 (
        .a       (A[3:0]),
        .b       (B[3:0]),
        .cin     (C_lookahead[0]),
        .sum     (Sum[3:0]),
        .p_group (P_block[0]),
        .g_group (G_block[0])
    );

    cla_4bit cla1 (
        .a       (A[7:4]),
        .b       (B[7:4]),
        .cin     (C_lookahead[1]),
        .sum     (Sum[7:4]),
        .p_group (P_block[1]),
        .g_group (G_block[1])
    );

    cla_4bit cla2 (
        .a       (A[11:8]),
        .b       (B[11:8]),
        .cin     (C_lookahead[2]),
        .sum     (Sum[11:8]),
        .p_group (P_block[2]),
        .g_group (G_block[2])
    );

    cla_4bit cla3 (
        .a       (A[15:12]),
        .b       (B[15:12]),
        .cin     (C_lookahead[3]),
        .sum     (Sum[15:12]),
        .p_group (P_block[3]),
        .g_group (G_block[3])
    );

    assign C_lookahead[1] =
        G_block[0] |
        (P_block[0] & C_lookahead[0]);

    assign C_lookahead[2] =
        G_block[1] |
        (P_block[1] & G_block[0]) |
        (P_block[1] & P_block[0] & C_lookahead[0]);

    assign C_lookahead[3] =
        G_block[2] |
        (P_block[2] & G_block[1]) |
        (P_block[2] & P_block[1] & G_block[0]) |
        (P_block[2] & P_block[1] & P_block[0] & C_lookahead[0]);

    assign Cout =
        G_block[3] |
        (P_block[3] & G_block[2]) |
        (P_block[3] & P_block[2] & G_block[1]) |
        (P_block[3] & P_block[2] & P_block[1] & G_block[0]) |
        (P_block[3] & P_block[2] & P_block[1] & P_block[0] & C_lookahead[0]);

endmodule

module cla_8bit (
    input  logic [7:0] A,
    input  logic [7:0] B,
    input  logic       Cin,
    output logic [7:0] Sum,
    output logic       Cout
);

    logic [1:0] P_block;
    logic [1:0] G_block;
    logic [1:0] C_lookahead;

    assign C_lookahead[0] = Cin;

    cla_4bit cla0 (
        .a       (A[3:0]),
        .b       (B[3:0]),
        .cin     (C_lookahead[0]),
        .sum     (Sum[3:0]),
        .p_group (P_block[0]),
        .g_group (G_block[0])
    );

    cla_4bit cla1 (
        .a       (A[7:4]),
        .b       (B[7:4]),
        .cin     (C_lookahead[1]),
        .sum     (Sum[7:4]),
        .p_group (P_block[1]),
        .g_group (G_block[1])
    );

    assign C_lookahead[1] =
        G_block[0] |
        (P_block[0] & C_lookahead[0]);

    assign Cout =
        G_block[1] |
        (P_block[1] & G_block[0]) |
        (P_block[1] & P_block[0] & C_lookahead[0]);

endmodule

module cla_4bit (
    input  logic [3:0] a,
    input  logic [3:0] b,
    input  logic       cin,
    output logic [3:0] sum,
    output logic       p_group,
    output logic       g_group
);

    logic [3:0] p;
    logic [3:0] g;
    logic [3:0] c;

    assign p = a ^ b;
    assign g = a & b;

    assign c[0] = cin;

    assign c[1] =
        g[0] |
        (p[0] & c[0]);

    assign c[2] =
        g[1] |
        (p[1] & g[0]) |
        (p[1] & p[0] & c[0]);

    assign c[3] =
        g[2] |
        (p[2] & g[1]) |
        (p[2] & p[1] & g[0]) |
        (p[2] & p[1] & p[0] & c[0]);

    assign sum = p ^ c;

    assign p_group =
        p[3] & p[2] & p[1] & p[0];

    assign g_group =
        g[3] |
        (p[3] & g[2]) |
        (p[3] & p[2] & g[1]) |
        (p[3] & p[2] & p[1] & g[0]);

endmodule
