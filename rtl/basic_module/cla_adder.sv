// Carry-lookahead adder with a configurable width.
module cla_adder #(
    parameter integer WIDTH = 32
)(
    input  logic [WIDTH-1:0] A,
    input  logic [WIDTH-1:0] B,
    input  logic             Cin,

    output logic [WIDTH-1:0] Sum,
    output logic             Cout
);

    localparam integer NUM_BLOCKS = (WIDTH + 3) / 4;
    localparam integer PAD_WIDTH  = NUM_BLOCKS * 4;
    localparam integer PAD_BITS   = PAD_WIDTH - WIDTH;

    logic [PAD_WIDTH-1:0] A_pad;
    logic [PAD_WIDTH-1:0] B_pad;
    logic [PAD_WIDTH-1:0] Sum_pad;

    logic [NUM_BLOCKS-1:0] P_block;
    logic [NUM_BLOCKS-1:0] G_block;
    logic [NUM_BLOCKS:0]   C_lookahead;

    assign A_pad = {{PAD_BITS{1'b1}}, A};
    assign B_pad = {{PAD_BITS{1'b0}}, B};

    assign C_lookahead[0] = Cin;

    genvar i, j;

    generate

        for (i = 0; i < NUM_BLOCKS; i = i + 1) begin : CLA_BLOCK

            cla_4bit u_cla (
                .a       (A_pad[4*i +: 4]),
                .b       (B_pad[4*i +: 4]),
                .cin     (C_lookahead[i]),
                .sum     (Sum_pad[4*i +: 4]),
                .p_group (P_block[i]),
                .g_group (G_block[i])
            );

        end

        for (i = 0; i < NUM_BLOCKS; i = i + 1) begin : CLA_CARRY

            logic [i+1:0] carry_terms;

            assign carry_terms[0] =
                Cin & (&P_block[i:0]);

            for (j = 0; j <= i; j = j + 1) begin : PG_TERM

                if (j == i) begin : LAST_TERM

                    assign carry_terms[j+1] = G_block[j];

                end else begin : PROPAGATE_TERM

                    assign carry_terms[j+1] =
                        G_block[j] & (&P_block[i:j+1]);

                end

            end

            assign C_lookahead[i+1] = |carry_terms;

        end

    endgenerate

    assign Sum  = Sum_pad[WIDTH-1:0];
    assign Cout = C_lookahead[NUM_BLOCKS];

endmodule
