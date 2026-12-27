// On-chip memory for one Q tile and two banks of K/V tiles,
// so the next K/V tile can load while the current one is computed.
module tile_buffer #(
    parameter int BR = 16,
    parameter int BC = 64
)(
    input logic clk, rst_n,
    input logic wr_en,
    input logic kv_load_bank, kv_compute_bank,
    input logic [1:0] wr_tensor,
    input logic wr_scale,
    input logic [5:0] wr_token,
    input logic [255:0] wr_data,
    input logic [15:0] wr_scale_data,
    input logic q_rd_en, q2_rd_en, k_rd_en, v_rd_en,
    input logic [3:0] q_rd_addr, q2_rd_addr,
    input logic [5:0] k_rd_addr, v_rd_addr,
    output logic [255:0] q_data, q2_data, k_data, v_data,
    output logic [15:0] q_scale, q2_scale, k_scale, v_scale,
    output logic q_rd_valid, q2_rd_valid, k_rd_valid, v_rd_valid
);
    (* ramstyle = "M10K" *) logic [15:0] qs [0:BR-1];
    (* ramstyle = "M10K" *) logic [15:0] q2s [0:BR-1];
    (* ramstyle = "M10K" *) logic [15:0] ks [0:2*BC-1];
    (* ramstyle = "M10K" *) logic [15:0] vs [0:2*BC-1];

    localparam logic [31:0] BR_COUNT = BR;
    localparam logic [31:0] BC_COUNT = BC;
    logic wr_q_in_range, wr_kv_in_range;

    comparator #(.WIDTH(32)) u_q_write_range (
        .i_a({26'b0, wr_token}), .i_b(BR_COUNT), .i_unsigned(1'b1),
        .o_greater(), .o_less(wr_q_in_range), .o_equal()
    );
    comparator #(.WIDTH(32)) u_kv_write_range (
        .i_a({26'b0, wr_token}), .i_b(BC_COUNT), .i_unsigned(1'b1),
        .o_greater(), .o_less(wr_kv_in_range), .o_equal()
    );

    logic q_data_we, q2_data_we, k_data_we, v_data_we;
    assign q_data_we  = wr_en && !wr_scale && wr_q_in_range  && (wr_tensor == 2'd0);
    assign q2_data_we = wr_en && !wr_scale && wr_q_in_range  && (wr_tensor == 2'd3);
    assign k_data_we  = wr_en && !wr_scale && wr_kv_in_range && (wr_tensor == 2'd1);
    assign v_data_we  = wr_en && !wr_scale && wr_kv_in_range && (wr_tensor == 2'd2);

    localparam integer SLICE_W = 32;
    localparam integer NUM_SLICES = 256 / SLICE_W;
    genvar g;
    generate
        for (g = 0; g < NUM_SLICES; g = g + 1) begin : GEN_DATA_SLICE
            (* keep_hierarchy = "yes" *)
            tile_buffer_data_slice #(.DEPTH(BR), .DATA_W(SLICE_W), .RD_AW(4)) u_q_slice (
                .clk(clk), .wr_en(q_data_we), .wr_token({1'b0,wr_token}),
                .wr_data(wr_data[g*SLICE_W +: SLICE_W]),
                .rd_en(q_rd_en), .rd_addr(q_rd_addr),
                .rd_data(q_data[g*SLICE_W +: SLICE_W])
            );
            (* keep_hierarchy = "yes" *)
            tile_buffer_data_slice #(.DEPTH(BR), .DATA_W(SLICE_W), .RD_AW(4)) u_q2_slice (
                .clk(clk), .wr_en(q2_data_we), .wr_token({1'b0,wr_token}),
                .wr_data(wr_data[g*SLICE_W +: SLICE_W]),
                .rd_en(q2_rd_en), .rd_addr(q2_rd_addr),
                .rd_data(q2_data[g*SLICE_W +: SLICE_W])
            );
            (* keep_hierarchy = "yes" *)
            tile_buffer_data_slice #(.DEPTH(2*BC), .DATA_W(SLICE_W), .RD_AW(7)) u_k_slice (
                .clk(clk), .wr_en(k_data_we), .wr_token({kv_load_bank,wr_token}),
                .wr_data(wr_data[g*SLICE_W +: SLICE_W]),
                .rd_en(k_rd_en), .rd_addr({kv_compute_bank,k_rd_addr}),
                .rd_data(k_data[g*SLICE_W +: SLICE_W])
            );
            (* keep_hierarchy = "yes" *)
            tile_buffer_data_slice #(.DEPTH(2*BC), .DATA_W(SLICE_W), .RD_AW(7)) u_v_slice (
                .clk(clk), .wr_en(v_data_we), .wr_token({kv_load_bank,wr_token}),
                .wr_data(wr_data[g*SLICE_W +: SLICE_W]),
                .rd_en(v_rd_en), .rd_addr({kv_compute_bank,v_rd_addr}),
                .rd_data(v_data[g*SLICE_W +: SLICE_W])
            );
        end
    endgenerate

    always_ff @(posedge clk) begin
        if (wr_en && wr_scale) begin
            case (wr_tensor)
                2'd0: if (wr_q_in_range) qs[wr_token] <= wr_scale_data;
                2'd1: if (wr_kv_in_range) ks[{kv_load_bank,wr_token}] <= wr_scale_data;
                2'd2: if (wr_kv_in_range) vs[{kv_load_bank,wr_token}] <= wr_scale_data;
                2'd3: if (wr_q_in_range) q2s[wr_token] <= wr_scale_data;
                default: ;
            endcase
        end
        if (q_rd_en)  q_scale  <= qs[q_rd_addr];
        if (q2_rd_en) q2_scale <= q2s[q2_rd_addr];
        if (k_rd_en)  k_scale  <= ks[{kv_compute_bank,k_rd_addr}];
        if (v_rd_en)  v_scale  <= vs[{kv_compute_bank,v_rd_addr}];
    end
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin q_rd_valid<=0; q2_rd_valid<=0; k_rd_valid<=0; v_rd_valid<=0; end
        else begin q_rd_valid<=q_rd_en; q2_rd_valid<=q2_rd_en; k_rd_valid<=k_rd_en; v_rd_valid<=v_rd_en; end
    end
endmodule

(* keep_hierarchy = "yes" *)
module tile_buffer_data_slice #(
    parameter integer DEPTH = 16,
    parameter integer DATA_W = 32,
    parameter integer RD_AW = 4
)(
    input logic clk,
    input logic wr_en,
    input logic [6:0] wr_token,
    input logic [DATA_W-1:0] wr_data,
    input logic rd_en,
    input logic [RD_AW-1:0] rd_addr,
    output logic [DATA_W-1:0] rd_data
);
    (* ramstyle = "M10K" *) logic [DATA_W-1:0] mem [0:DEPTH-1];
    always_ff @(posedge clk) begin
        if (wr_en) mem[wr_token] <= wr_data;
        if (rd_en) rd_data <= mem[rd_addr];
    end
endmodule
