// 32-bit arithmetic right barrel shifter. Large shifts give all sign bits.
module sra32(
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
        {i_data[31], i_data[31:1]} :
        i_data;

    assign s2 =
        i_shiftla[1] ?
        {{2{s1[31]}}, s1[31:2]} :
        s1;

    assign s4 =
        i_shiftla[2] ?
        {{4{s2[31]}}, s2[31:4]} :
        s2;

    assign s8 =
        i_shiftla[3] ?
        {{8{s4[31]}}, s4[31:8]} :
        s4;

    assign s16 =
        i_shiftla[4] ?
        {{16{s8[31]}}, s8[31:16]} :
        s8;

    assign o_data =
        (|i_shiftla[9:5]) ?
        {32{i_data[31]}} :
        s16;

endmodule
