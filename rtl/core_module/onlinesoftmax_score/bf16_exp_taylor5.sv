// exp(x) for x <= 0, 18 pipeline stages. Computes exp(x/4) with a degree-5
// Taylor polynomial, then squares twice. Returns 0 when x <= -8.
module bf16_exp_taylor5(
    input logic clk, rst_n,
    input logic valid_in,
    input logic [15:0] x_in,
    output logic valid_out,
    output logic [15:0] exp_out
);
    localparam logic [15:0] BF16_ZERO = 16'h0000;
    localparam logic [15:0] BF16_ONE = 16'h3F80;
    localparam logic [15:0] BF16_NEG_INF = 16'hFF80;
    localparam logic [15:0] BF16_NEG_8 = 16'hC100;
    localparam logic [15:0] C_1_DIV_2 = 16'h3F00;
    localparam logic [15:0] C_1_DIV_6 = 16'h3E2B;
    localparam logic [15:0] C_1_DIV_24 = 16'h3D2B;
    localparam logic [15:0] C_1_DIV_120 = 16'h3C09;

    logic [7:0] x_exp, x_exp_minus2;
    logic exp_sub2_cout;
    logic exp_gt_2, zero_mag, subnormal, inf_nan;
    logic [15:0] div4_comb;
    logic neg8_gt_x;
    logic special_zero_comb, special_one_comb;

    assign x_exp = x_in[14:7];
    cla_8bit u_exp_sub2 (.A(x_exp), .B(8'hFD), .Cin(1'b1),
                         .Sum(x_exp_minus2), .Cout(exp_sub2_cout));
    assign exp_gt_2 = exp_sub2_cout && (|x_exp_minus2);
    assign zero_mag = (x_in[14:0] == 15'd0);
    assign subnormal = (x_exp == 8'h00);
    assign inf_nan = (x_exp == 8'hFF);
    assign div4_comb = zero_mag ? x_in :
                        subnormal ? {x_in[15],15'd0} :
                        inf_nan ? x_in :
                        exp_gt_2 ? {x_in[15],x_exp_minus2,x_in[6:0]} :
                                   {x_in[15],15'd0};
    bf16_greater_than u_cmp_neg8 (.a(BF16_NEG_8), .b(x_in),
                                  .a_gt_b(neg8_gt_x));
    assign special_zero_comb = (x_in == BF16_NEG_INF) ||
                               neg8_gt_x || (x_in == BF16_NEG_8);
    assign special_one_comb = zero_mag;

    logic [15:0] x_r [0:17];
    logic zero_r [0:17], one_r [0:17];
    logic valid_r [0:17];
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            x_r[0] <= '0;
            zero_r[0] <= 1'b0;
            one_r[0] <= 1'b0;
            valid_r[0] <= 1'b0;
        end else begin
            x_r[0] <= div4_comb;
            zero_r[0] <= special_zero_comb;
            one_r[0] <= special_one_comb;
            valid_r[0] <= valid_in;
        end
    end
    genvar i;
    generate for (i=1; i<=17; i=i+1) begin : G_SIDEBAND
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                x_r[i] <= '0;
                zero_r[i] <= 1'b0;
                one_r[i] <= 1'b0;
                valid_r[i] <= 1'b0;
            end else begin
                x_r[i] <= x_r[i-1];
                zero_r[i] <= zero_r[i-1];
                one_r[i] <= one_r[i-1];
                valid_r[i] <= valid_r[i-1];
            end
        end
    end endgenerate

    logic [15:0] h4_mul_w, h4_mul_r;
    bf16_mul u_h4_mul (.a(C_1_DIV_120), .b(x_r[0]), .y(h4_mul_w));
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) h4_mul_r <= '0;
        else h4_mul_r <= h4_mul_w;
    logic [15:0] h4_add_w, h4_add_r;
    bf16_add_sub u_h4_add (
        .clk(clk), .rst_n(rst_n), .capture_i(1'b1),
        .A(h4_mul_r), .B(C_1_DIV_24), .S(1'b0), .result(h4_add_w)
    );
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) h4_add_r <= '0;
        else h4_add_r <= h4_add_w;
    logic [15:0] h3_mul_w, h3_mul_r;
    bf16_mul u_h3_mul (.a(h4_add_r), .b(x_r[3]), .y(h3_mul_w));
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) h3_mul_r <= '0;
        else h3_mul_r <= h3_mul_w;
    logic [15:0] h3_add_w, h3_add_r;
    bf16_add_sub u_h3_add (
        .clk(clk), .rst_n(rst_n), .capture_i(1'b1),
        .A(h3_mul_r), .B(C_1_DIV_6), .S(1'b0), .result(h3_add_w)
    );
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) h3_add_r <= '0;
        else h3_add_r <= h3_add_w;
    logic [15:0] h2_mul_w, h2_mul_r;
    bf16_mul u_h2_mul (.a(h3_add_r), .b(x_r[6]), .y(h2_mul_w));
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) h2_mul_r <= '0;
        else h2_mul_r <= h2_mul_w;
    logic [15:0] h2_add_w, h2_add_r;
    bf16_add_sub u_h2_add (
        .clk(clk), .rst_n(rst_n), .capture_i(1'b1),
        .A(h2_mul_r), .B(C_1_DIV_2), .S(1'b0), .result(h2_add_w)
    );
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) h2_add_r <= '0;
        else h2_add_r <= h2_add_w;
    logic [15:0] h1_mul_w, h1_mul_r;
    bf16_mul u_h1_mul (.a(h2_add_r), .b(x_r[9]), .y(h1_mul_w));
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) h1_mul_r <= '0;
        else h1_mul_r <= h1_mul_w;
    logic [15:0] h1_add_w, h1_add_r;
    bf16_add_sub u_h1_add (
        .clk(clk), .rst_n(rst_n), .capture_i(1'b1),
        .A(h1_mul_r), .B(BF16_ONE), .S(1'b0), .result(h1_add_w)
    );
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) h1_add_r <= '0;
        else h1_add_r <= h1_add_w;
    logic [15:0] base_mul_w, base_mul_r;
    bf16_mul u_base_mul (.a(h1_add_r), .b(x_r[12]), .y(base_mul_w));
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) base_mul_r <= '0;
        else base_mul_r <= base_mul_w;
    logic [15:0] base_add_w, base_add_r;
    bf16_add_sub u_base_add (
        .clk(clk), .rst_n(rst_n), .capture_i(1'b1),
        .A(base_mul_r), .B(BF16_ONE), .S(1'b0), .result(base_add_w)
    );
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) base_add_r <= '0;
        else base_add_r <= base_add_w[15] ? BF16_ZERO : base_add_w;
    logic [15:0] p2_w, p2_r;
    bf16_mul u_p2 (.a(base_add_r), .b(base_add_r), .y(p2_w));
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) p2_r <= '0;
        else p2_r <= p2_w;
    logic [15:0] p4_w, p4_r;
    bf16_mul u_p4 (.a(p2_r), .b(p2_r), .y(p4_w));
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) p4_r <= '0;
        else p4_r <= p4_w;
    assign valid_out = valid_r[17];
	assign exp_out = zero_r[17] ? BF16_ZERO :
						  one_r[17]  ? BF16_ONE  :
						  p4_r[15]  ? BF16_ZERO :
											p4_r;

endmodule

module bf16_greater_than (
    input  logic [15:0] a,
    input  logic [15:0] b,
    output logic        a_gt_b
);

    logic sign_a, sign_b;
    logic mag_gt, mag_lt;
    logic same_sign;
    logic diff_sign_result;
    logic same_sign_result;

    assign sign_a = a[15];
    assign sign_b = b[15];

    comparator #(.WIDTH(15)) u_magnitude_cmp (
        .i_a        (a[14:0]),
        .i_b        (b[14:0]),
        .i_unsigned (1'b1),
        .o_greater  (mag_gt),
        .o_less     (mag_lt),
        .o_equal    ()
    );

    assign same_sign = ~(sign_a ^ sign_b);

    assign diff_sign_result = ~sign_a & sign_b;

    assign same_sign_result = sign_a ?
                              mag_lt :
                              mag_gt;

    assign a_gt_b = same_sign ?
                    same_sign_result :
                    diff_sign_result;

endmodule
