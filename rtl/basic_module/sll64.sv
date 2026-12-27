// 64-bit left barrel shifter. Shifts of 64 or more give zero.
module sll64(
    input  logic [63:0] i_data,
    input  logic [9:0]  i_shiftla,
    output logic [63:0] o_data
);

    logic [63:0] s1;
    logic [63:0] s2;
    logic [63:0] s4;
    logic [63:0] s8;
    logic [63:0] s16;
    logic [63:0] s32;

    assign s1 =
        i_shiftla[0] ?
        {i_data[62:0], 1'b0} :
        i_data;

    assign s2 =
        i_shiftla[1] ?
        {s1[61:0], 2'b0} :
        s1;

    assign s4 =
        i_shiftla[2] ?
        {s2[59:0], 4'b0} :
        s2;

    assign s8 =
        i_shiftla[3] ?
        {s4[55:0], 8'b0} :
        s4;

    assign s16 =
        i_shiftla[4] ?
        {s8[47:0], 16'b0} :
        s8;

    assign s32 =
        i_shiftla[5] ?
        {s16[31:0], 32'b0} :
        s16;

    assign o_data =
        (|i_shiftla[9:6]) ?
        64'b0 :
        s32;

endmodule

module sll32(
    input  logic [31:0] i_data,
    input  logic [9:0]  i_shiftla,
    output logic [31:0] o_data
);

    logic [31:0] s1;
    logic [31:0] s2;
    logic [31:0] s4;
    logic [31:0] s8;
    logic [31:0] s16;

    assign s1 =
        i_shiftla[0] ?
        {i_data[30:0], 1'b0} :
        i_data;

    assign s2 =
        i_shiftla[1] ?
        {s1[29:0], 2'b0} :
        s1;

    assign s4 =
        i_shiftla[2] ?
        {s2[27:0], 4'b0} :
        s2;

    assign s8 =
        i_shiftla[3] ?
        {s4[23:0], 8'b0} :
        s4;

    assign s16 =
        i_shiftla[4] ?
        {s8[15:0], 16'b0} :
        s8;

    assign o_data =
        (|i_shiftla[9:5]) ?
        32'b0 :
        s16;

endmodule

module sll16(
    input  logic [15:0] i_data,
    input  logic [9:0]  i_shiftla,
    output logic [15:0] o_data
);

    logic [15:0] s1;
    logic [15:0] s2;
    logic [15:0] s4;
    logic [15:0] s8;

    assign s1 =
        i_shiftla[0] ?
        {i_data[14:0], 1'b0} :
        i_data;

    assign s2 =
        i_shiftla[1] ?
        {s1[13:0], 2'b0} :
        s1;

    assign s4 =
        i_shiftla[2] ?
        {s2[11:0], 4'b0} :
        s2;

    assign s8 =
        i_shiftla[3] ?
        {s4[7:0], 8'b0} :
        s4;

    assign o_data =
        (|i_shiftla[9:4]) ?
        16'b0 :
        s8;

endmodule
