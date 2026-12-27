// Multiplies two E2M1 numbers. Each input is decoded as value x 2,
// so the 9-bit signed product is the real product x 4.
module e2m1_mul(
    input logic [3:0] q,
    input logic [3:0] k,
    output logic [8:0] p
);

    logic sign_q;
    logic sign_k;
    logic [3:0] q_decoded;
    logic [3:0] k_decoded;
    logic [7:0] unsigned_product;
    logic [7:0] cout_product;
    logic [8:0] extend_unsigned_product;
    logic [8:0] xor_extend_unsigned_product;

    assign sign_q = q[3];
    assign sign_k = k[3];

    decode_e2m1 u_decode_q(.a(q[2:0]), .b(q_decoded));
    decode_e2m1 u_decode_k(.a(k[2:0]), .b(k_decoded));

    unsigned_4bitmultipilier u_unsigned_mul(.a(q_decoded), .b(k_decoded), .p(unsigned_product));
    assign extend_unsigned_product = {1'b0, unsigned_product};
    assign xor_extend_unsigned_product = extend_unsigned_product ^ {9{sign_q ^ sign_k}};

    fa u11(.a(xor_extend_unsigned_product[0]), .b(1'b0), .cin(sign_q ^ sign_k), .s(p[0]), .cout(cout_product[0]));
    fa u12(.a(xor_extend_unsigned_product[1]), .b(1'b0), .cin(cout_product[0]), .s(p[1]), .cout(cout_product[1]));
    fa u13(.a(xor_extend_unsigned_product[2]), .b(1'b0), .cin(cout_product[1]), .s(p[2]), .cout(cout_product[2]));
    fa u14(.a(xor_extend_unsigned_product[3]), .b(1'b0), .cin(cout_product[2]), .s(p[3]), .cout(cout_product[3]));
    fa u15(.a(xor_extend_unsigned_product[4]), .b(1'b0), .cin(cout_product[3]), .s(p[4]), .cout(cout_product[4]));
    fa u16(.a(xor_extend_unsigned_product[5]), .b(1'b0), .cin(cout_product[4]), .s(p[5]), .cout(cout_product[5]));
    fa u17(.a(xor_extend_unsigned_product[6]), .b(1'b0), .cin(cout_product[5]), .s(p[6]), .cout(cout_product[6]));
    fa u18(.a(xor_extend_unsigned_product[7]), .b(1'b0), .cin(cout_product[6]), .s(p[7]), .cout(cout_product[7]));
    fa u19(.a(xor_extend_unsigned_product[8]), .b(1'b0), .cin(cout_product[7]), .s(p[8]), .cout());

endmodule

module decode_e2m1(
    input logic [2:0] a,
    output logic [3:0] b
);

assign b[3] = a[2] & a[1];
assign b[2] = a[2] & (~a[1] | a[0]);
assign b[1] = ((~a[2]) & a[1]) | (a[2] & (~a[1]) & a[0]);
assign b[0] = (~a[2]) & a[0];

endmodule

module unsigned_4bitmultipilier(
    input logic [3:0] a,
    input logic [3:0] b,
    output logic [7:0] p
);
    logic s01, s02, s03, s04, s05, s06, s07, s08, s09, s10;
    logic c01, c02, c03, c04, c05, c06, c07, c08, c09, c10;
    logic co_cla;
    logic p00, p01, p02, p03, p10, p11, p12, p13, p20, p21, p22, p23, p30, p31, p32, p33;

    assign p00 = a[0] & b[0];
    assign p01 = a[0] & b[1];
    assign p02 = a[0] & b[2];
    assign p03 = a[0] & b[3];
    assign p10 = a[1] & b[0];
    assign p11 = a[1] & b[1];
    assign p12 = a[1] & b[2];
    assign p13 = a[1] & b[3];
    assign p20 = a[2] & b[0];
    assign p21 = a[2] & b[1];
    assign p22 = a[2] & b[2];
    assign p23 = a[2] & b[3];
    assign p30 = a[3] & b[0];
    assign p31 = a[3] & b[1];
    assign p32 = a[3] & b[2];
    assign p33 = a[3] & b[3];

    fa u1(.a(p01), .b(p10), .cin(1'b0), .s(s01), .cout(c01));
    fa u2(.a(p02), .b(p11), .cin(p20), .s(s02), .cout(c02));
    fa u3(.a(p03), .b(p12), .cin(p21), .s(s03), .cout(c03));
    fa u4(.a(p13), .b(p22), .cin(p31), .s(s04), .cout(c04));
    fa u5(.a(1'b0), .b(p23), .cin(p32), .s(s05), .cout(c05));

    fa u6(.a(s02), .b(c01), .cin(1'b0), .s(s06), .cout(c06));
    fa u7(.a(s03), .b(c02), .cin(p30), .s(s07), .cout(c07));
    fa u8(.a(s04), .b(c03), .cin(1'b0), .s(s08), .cout(c08));
    fa u9(.a(s05), .b(c04), .cin(1'b0), .s(s09), .cout(c09));
    fa u10(.a(p33), .b(c05), .cin(1'b0), .s(s10), .cout(c10));

    assign p[0] = p00;
    assign p[1] = s01;
    assign p[2] = s06;
    cla_4bit u_cla (
        .a       ({s10, s09, s08, s07}),
        .b       ({c09, c08, c07, c06}),
        .cin     (1'b0),
        .sum     (p[6:3]),
        .p_group (),
        .g_group (co_cla)
    );

    assign p[7] = c10 ^ co_cla;

endmodule
