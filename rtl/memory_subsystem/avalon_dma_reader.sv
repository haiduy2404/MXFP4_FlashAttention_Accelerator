// Avalon-MM read master. Reads tile data and scales from DDR3, up to 8 beats per burst.
module avalon_dma_reader #(
    parameter int BR = 16,
    parameter int BC = 64
)(
    input logic clk, rst_n,
    input logic cmd_valid,
    output logic cmd_ready,
    input dma_tile_pkg::dma_read_cmd_t cmd,
    output logic dma_busy, dma_done, dma_error,
    output dma_tile_pkg::dma_error_code_t dma_error_code,
    output logic [31:0] avm_address,
    output logic avm_read,
    output logic [31:0] avm_byteenable,
    output logic [7:0] avm_burstcount,
    input logic avm_waitrequest,
    input logic [255:0] avm_readdata,
    input logic avm_readdatavalid,
    output logic buf_wr_en,
    output logic [1:0] buf_tensor,
    output logic buf_scale,
    output logic [5:0] buf_token,
    output logic [255:0] buf_data,
    output logic [15:0] buf_scale_data
);
    import dma_tile_pkg::*;
    typedef enum logic [2:0] {IDLE, DATA_ISSUE, DATA_RECV, SCALE_ISSUE, SCALE_RECV, SCALE_WRITE, FINISH, FAIL} state_t;
    state_t state;
    dma_read_cmd_t saved;
    logic [6:0] total, received, received_next, left;
    logic [3:0] burst, pending, pending_dec, burst_dec;
    logic [7:0] page_left;
    logic [31:0] data_addr, scale_addr, scale_offset, scale_offset_next, scale_remaining;
    logic [5:0] scale_bytes, token, token_next;
    logic [5:0] scale_room,scale_end_lane;
    logic [4:0] scale_first_word,scale_stop_word;
    logic [31:0] mask_lo;
    logic [4:0] scale_idx, scale_idx_next, scale_words;
    logic [255:0] scale_beat;
    logic [31:0] mask;
    logic [32:0] end_addr, dst_end;
    logic [31:0] cmd_tokens, limit;
    logic bad_dst, bad_len, left_gt8, page_lt_burst;
    logic [3:0] capped;
    logic data_fire, data_return, scale_fire;
    assign cmd_tokens = cmd.data_type==DATA_FP4 ? {5'd0,cmd.byte_count[31:5]} : {1'b0,cmd.byte_count[31:1]};
    assign limit = (cmd.tensor_sel==TENSOR_Q || cmd.tensor_sel==TENSOR_Q2) ? BR : BC;
    cla_adder #(.WIDTH(33)) u_dst (.A({27'd0,cmd.dst_offset}),.B({1'b0,cmd_tokens}),.Cin(1'b0),.Sum(dst_end),.Cout());
    comparator #(.WIDTH(33)) u_dst_cmp (.i_a(dst_end),.i_b({1'b0,limit}),.i_unsigned(1'b1),.o_greater(bad_dst),.o_less(),.o_equal());
    cla_adder #(.WIDTH(33)) u_end (.A({1'b0,cmd.src_addr}),.B({1'b0,cmd.byte_count}),.Cin(1'b0),.Sum(end_addr),.Cout());
    assign bad_len = (cmd.data_type==DATA_FP4 ? ((|cmd.src_addr[4:0]) || (|cmd.byte_count[4:0])) : (cmd.src_addr[0] || cmd.byte_count[0])) || (end_addr[32] && (|end_addr[31:0]));
    cla_adder #(.WIDTH(7)) u_left (.A(total),.B(~received),.Cin(1'b1),.Sum(left),.Cout());
    comparator #(.WIDTH(7)) u_left_cmp (.i_a(left),.i_b(7'd8),.i_unsigned(1'b1),.o_greater(left_gt8),.o_less(),.o_equal());
    assign capped=left_gt8 ? 4'd8 : left[3:0];
    cla_adder #(.WIDTH(32)) u_data_addr (.A(saved.src_addr),.B({20'd0,received,5'd0}),.Cin(1'b0),.Sum(data_addr),.Cout());
    cla_adder #(.WIDTH(8)) u_page (.A(8'd128),.B(~{1'b0,data_addr[11:5]}),.Cin(1'b1),.Sum(page_left),.Cout());
    comparator #(.WIDTH(8)) u_page_cmp (.i_a(page_left),.i_b({4'd0,capped}),.i_unsigned(1'b1),.o_greater(),.o_less(page_lt_burst),.o_equal());
    assign burst=page_lt_burst ? page_left[3:0] : capped;
    cla_adder #(.WIDTH(7)) u_received (.A(received),.B(7'd0),.Cin(1'b1),.Sum(received_next),.Cout());
    cla_adder #(.WIDTH(4)) u_pending (.A(pending),.B(4'hf),.Cin(1'b0),.Sum(pending_dec),.Cout());
    cla_adder #(.WIDTH(6)) u_token (.A(token),.B(6'd0),.Cin(1'b1),.Sum(token_next),.Cout());
    cla_adder #(.WIDTH(5)) u_scale_idx (.A(scale_idx),.B(5'd0),.Cin(1'b1),.Sum(scale_idx_next),.Cout());
    cla_adder #(.WIDTH(32)) u_scale_addr (.A(saved.src_addr),.B(scale_offset),.Cin(1'b0),.Sum(scale_addr),.Cout());
    cla_adder #(.WIDTH(32)) u_scale_rem (.A(saved.byte_count),.B(~scale_offset),.Cin(1'b1),.Sum(scale_remaining),.Cout());
    cla_adder #(.WIDTH(6)) u_scale_room(.A(6'd32),.B(~{1'b0,scale_addr[4:0]}),.Cin(1'b1),.Sum(scale_room),.Cout());
    logic scale_rem_short;
    comparator #(.WIDTH(32)) u_scale_short(.i_a(scale_remaining),.i_b({26'd0,scale_room}),.i_unsigned(1'b1),.o_greater(),.o_less(scale_rem_short),.o_equal());
    assign scale_bytes=scale_rem_short ? scale_remaining[5:0] : scale_room;
    cla_adder #(.WIDTH(6)) u_scale_lane(.A({1'b0,scale_addr[4:0]}),.B(scale_bytes),.Cin(1'b0),.Sum(scale_end_lane),.Cout());
    assign scale_first_word={1'b0,scale_addr[4:1]};
    assign scale_stop_word=scale_end_lane[5:1];
    cla_adder #(.WIDTH(32)) u_scale_off (.A(scale_offset),.B({26'd0,scale_bytes}),.Cin(1'b0),.Sum(scale_offset_next),.Cout());
    sll32 u_mask (.i_data(32'hffffffff),.i_shiftla({4'd0,scale_end_lane}),.o_data(mask));
    sll32 u_mask_lo(.i_data(32'hffffffff),.i_shiftla({5'd0,scale_addr[4:0]}),.o_data(mask_lo));
    cla_adder #(.WIDTH(4)) u_burst_dec (.A(burst),.B(4'hf),.Cin(1'b0),.Sum(burst_dec),.Cout());
    assign cmd_ready=state==IDLE; assign dma_busy=state!=IDLE;
    assign avm_read=state==DATA_ISSUE || state==SCALE_ISSUE;
    assign avm_address=state==DATA_ISSUE ? data_addr : {scale_addr[31:5],5'b0};
    assign avm_burstcount=state==DATA_ISSUE ? {4'd0,burst} : 8'd1;
    assign avm_byteenable=state==DATA_ISSUE ? 32'hffffffff : (~mask & mask_lo);
    assign data_fire=state==DATA_ISSUE && !avm_waitrequest;
    assign data_return=avm_readdatavalid && (state==DATA_RECV || data_fire);
    assign scale_fire=state==SCALE_ISSUE && !avm_waitrequest;
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state<=IDLE; saved<='0; total<=0; received<=0; pending<=0; token<=0;
            scale_offset<=0; scale_idx<=0; scale_words<=0; scale_beat<=0;
            buf_wr_en<=0; buf_tensor<=0; buf_scale<=0; buf_token<=0; buf_data<=0; buf_scale_data<=0;
            dma_done<=0; dma_error<=0; dma_error_code<=DMA_ERR_NONE;
        end else begin
            buf_wr_en<=0; dma_done<=0; dma_error<=0;
            case(state)
                IDLE: if(cmd_valid) begin
                    saved<=cmd; total<=cmd_tokens[6:0]; received<=0; pending<=0; token<=cmd.dst_offset; scale_offset<=0;
                    if(cmd.byte_count==0) begin dma_error_code<=DMA_ERR_ZERO_LEN; state<=FAIL; end
                    else if(bad_len) begin dma_error_code<=DMA_ERR_BAD_LENGTH; state<=FAIL; end
                    else if(bad_dst) begin dma_error_code<=DMA_ERR_DST_RANGE; state<=FAIL; end
                    else begin dma_error_code<=DMA_ERR_NONE; state<=cmd.data_type==DATA_FP4 ? DATA_ISSUE : SCALE_ISSUE; end
                end
                DATA_ISSUE: if(data_fire) begin
                    pending<=burst; state<=DATA_RECV;
                    if(data_return) begin
                        pending<=burst_dec;
                        if(received_next==total) state<=FINISH;
                        else if(burst==1) state<=DATA_ISSUE;
                    end
                end
                DATA_RECV: if(data_return) begin
                    pending<=pending_dec;
                    if(received_next==total) state<=FINISH;
                    else if(pending==1) state<=DATA_ISSUE;
                end
                SCALE_ISSUE: if(scale_fire) begin
                    state<=SCALE_RECV;
                    if(avm_readdatavalid) begin scale_beat<=avm_readdata; scale_idx<=scale_first_word; scale_words<=scale_stop_word; state<=SCALE_WRITE; end
                end
                SCALE_RECV: if(avm_readdatavalid) begin scale_beat<=avm_readdata; scale_idx<=scale_first_word; scale_words<=scale_stop_word; state<=SCALE_WRITE; end
                SCALE_WRITE: begin
                    buf_wr_en<=1; buf_tensor<=saved.tensor_sel; buf_scale<=1; buf_token<=token;
                    buf_scale_data<=scale_beat[{scale_idx,4'b0000} +:16]; token<=token_next; scale_idx<=scale_idx_next;
                    if(scale_idx_next==scale_words) begin scale_offset<=scale_offset_next; state<=scale_offset_next==saved.byte_count ? FINISH : SCALE_ISSUE; end
                end
                FINISH: begin dma_done<=1; state<=IDLE; end
                FAIL: begin dma_error<=1; state<=IDLE; end
                default: state<=FAIL;
            endcase
            if(data_return) begin
                buf_wr_en<=1; buf_tensor<=saved.tensor_sel; buf_scale<=0; buf_token<=token; buf_data<=avm_readdata;
                token<=token_next; received<=received_next;
            end
        end
    end
endmodule
