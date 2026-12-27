// 32-bit logical right barrel shifter. Shifts of 32 or more give zero.
module srl32(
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
        {1'b0, i_data[31:1]} :
        i_data;

    assign s2 =
        i_shiftla[1] ?
        {2'b0, s1[31:2]} :
        s1;

    assign s4 =
        i_shiftla[2] ?
        {4'b0, s2[31:4]} :
        s2;

    assign s8 =
        i_shiftla[3] ?
        {8'b0, s4[31:8]} :
        s4;

    assign s16 =
        i_shiftla[4] ?
        {16'b0, s8[31:16]} :
        s8;

    assign o_data =
        (|i_shiftla[9:5]) ?
        32'b0 :
        s16;

endmodule

module srl16(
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
        {1'b0, i_data[15:1]} :
        i_data;

    assign s2 =
        i_shiftla[1] ?
        {2'b0, s1[15:2]} :
        s1;

    assign s4 =
        i_shiftla[2] ?
        {4'b0, s2[15:4]} :
        s2;

    assign s8 =
        i_shiftla[3] ?
        {8'b0, s4[15:8]} :
        s4;

    assign o_data =
        (|i_shiftla[9:4]) ?
        16'b0 :
        s8;

endmodule
