// Control and status registers, accessed by the ARM processor over Avalon-MM.
module attention_control_csr #(
    parameter int DEBUG_DEPTH = 2048,
    parameter int DEBUG_AW = (DEBUG_DEPTH > 1) ? $clog2(DEBUG_DEPTH) : 1
)(
    input  logic         clk,
    input  logic         reset_n,
    input  logic [4:0]   avs_address,
    input  logic         avs_read,
    input  logic         avs_write,
    input  logic [31:0]  avs_writedata,
    input  logic [3:0]   avs_byteenable,
    output logic [31:0]  avs_readdata,
    output logic         avs_waitrequest,

    output logic         job_start_o,
    output logic         fault_clear_o,
    input  logic         job_ready_i,
    input  logic         job_busy_i,
    input  logic         job_done_i,
    input  logic         job_error_i,
    input  logic         compute_error_i,

    output logic [31:0]  q_data_base_o,
    output logic [31:0]  q_scale_base_o,
    output logic [31:0]  k_data_base_o,
    output logic [31:0]  k_scale_base_o,
    output logic [31:0]  v_data_base_o,
    output logic [31:0]  v_scale_base_o,
    output logic [31:0]  q_token_count_o,
    output logic [31:0]  kv_token_count_o,
    output logic [31:0]  q_position_base_o,
    output logic [31:0]  kv_position_base_o,

    output logic         debug_enable_o,
    output logic         debug_rd_en_o,
    output logic [11:0]  debug_rd_word_addr_o,
    input  logic [31:0]  debug_rd_data_i,
    input  logic         debug_rd_valid_i,
    input  logic [11:0]  debug_capture_count_i,
    input  logic         debug_overflow_i,

    output logic [31:0]  o_base_o,
    output logic [31:0]  o_capacity_bytes_o,
    output logic [31:0]  o_token_stride_bytes_o,
    output logic [31:0]  o_expected_count_o,
    input  logic [31:0]  writer_result_count_i,
    input  logic         writer_busy_i,
    input  logic         writer_done_i,
    input  logic         writer_error_i,
    input  logic [31:0]  writer_error_addr_i
);
    localparam logic [4:0]
        REG_CONTROL        = 5'h00,
        REG_STATUS         = 5'h01,
        REG_Q_DATA_BASE    = 5'h02,
        REG_Q_SCALE_BASE   = 5'h03,
        REG_K_DATA_BASE    = 5'h04,
        REG_K_SCALE_BASE   = 5'h05,
        REG_V_DATA_BASE    = 5'h06,
        REG_V_SCALE_BASE   = 5'h07,
        REG_Q_TOKEN_COUNT  = 5'h08,
        REG_KV_TOKEN_COUNT = 5'h09,
        REG_Q_POSITION     = 5'h0A,
        REG_KV_POSITION    = 5'h0B,
        REG_ID             = 5'h0C,
        REG_DEBUG_CONTROL  = 5'h0D,
        REG_DEBUG_INDEX    = 5'h0E,
        REG_DEBUG_DATA     = 5'h0F,
        REG_O_BASE         = 5'h10,
        REG_O_CAPACITY     = 5'h11,
        REG_O_STRIDE       = 5'h12,
        REG_RESULT_COUNT   = 5'h13,
        REG_WRITER_STATUS  = 5'h14,
        REG_WRITER_ERRADDR = 5'h15,
        REG_O_EXPECTED     = 5'h16,
        REG_BUILD_ID0     = 5'h17,
        REG_BUILD_ID1     = 5'h18,
        REG_BUILD_ID2     = 5'h19,
        REG_BUILD_ID3     = 5'h1A;

    logic done_sticky, error_sticky, compute_error_sticky;
    logic start_rejected_sticky;
    logic writer_done_sticky, writer_error_sticky;
    logic [11:0] debug_word_index;
    logic [31:0] debug_index_merged;
    logic        accept_start;

    logic [31:0] byte_mask;
    logic [31:0] masked_writedata;

    always_comb begin
        byte_mask = 32'b0;
        if (avs_byteenable[0]) byte_mask[7:0]   = 8'hFF;
        if (avs_byteenable[1]) byte_mask[15:8]  = 8'hFF;
        if (avs_byteenable[2]) byte_mask[23:16] = 8'hFF;
        if (avs_byteenable[3]) byte_mask[31:24] = 8'hFF;
    end

    assign masked_writedata = avs_writedata & byte_mask;
    assign debug_index_merged = ({20'd0, debug_word_index} & ~byte_mask) |
                                masked_writedata;
    assign avs_waitrequest = 1'b0;
    assign debug_rd_en_o = 1'b1;
    assign debug_rd_word_addr_o = debug_word_index;

    assign accept_start = avs_write && avs_address == REG_CONTROL &&
                          avs_byteenable[0] && avs_writedata[0] &&
                          job_ready_i && !job_start_o;

    always_comb begin
        avs_readdata = 32'd0;
        case (avs_address)
            REG_CONTROL:        avs_readdata = 32'd0;
            REG_STATUS:         avs_readdata = {26'd0, start_rejected_sticky,
                                                compute_error_sticky, error_sticky,
                                                done_sticky, job_busy_i, job_ready_i};
            REG_Q_DATA_BASE:    avs_readdata = q_data_base_o;
            REG_Q_SCALE_BASE:   avs_readdata = q_scale_base_o;
            REG_K_DATA_BASE:    avs_readdata = k_data_base_o;
            REG_K_SCALE_BASE:   avs_readdata = k_scale_base_o;
            REG_V_DATA_BASE:    avs_readdata = v_data_base_o;
            REG_V_SCALE_BASE:   avs_readdata = v_scale_base_o;
            REG_Q_TOKEN_COUNT:  avs_readdata = q_token_count_o;
            REG_KV_TOKEN_COUNT: avs_readdata = kv_token_count_o;
            REG_Q_POSITION:     avs_readdata = q_position_base_o;
            REG_KV_POSITION:    avs_readdata = kv_position_base_o;
            REG_ID:             avs_readdata = 32'h514B3032;
            REG_DEBUG_CONTROL:  avs_readdata = {4'd0, debug_capture_count_i, 14'd0,
                                                 debug_overflow_i, debug_enable_o};
            REG_DEBUG_INDEX:    avs_readdata = 32'(debug_word_index);
            REG_DEBUG_DATA:     avs_readdata = debug_rd_valid_i ? debug_rd_data_i : 32'd0;
            REG_O_BASE:         avs_readdata = o_base_o;
            REG_O_CAPACITY:     avs_readdata = o_capacity_bytes_o;
            REG_O_STRIDE:       avs_readdata = o_token_stride_bytes_o;
            REG_RESULT_COUNT:   avs_readdata = writer_result_count_i;
            REG_WRITER_STATUS:  avs_readdata = {29'd0, writer_error_sticky,
                                                writer_done_sticky, writer_busy_i};
            REG_WRITER_ERRADDR: avs_readdata = writer_error_addr_i;
            REG_O_EXPECTED:     avs_readdata = o_expected_count_o;
            REG_BUILD_ID0:     avs_readdata = 32'h85B0122B;
            REG_BUILD_ID1:     avs_readdata = 32'h713569C5;
            REG_BUILD_ID2:     avs_readdata = 32'hADEA7E73;
            REG_BUILD_ID3:     avs_readdata = 32'hDEF8F653;
            default:            avs_readdata = 32'd0;
        endcase
    end

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            job_start_o          <= 1'b0;
            fault_clear_o        <= 1'b0;
            done_sticky          <= 1'b0;
            error_sticky         <= 1'b0;
            compute_error_sticky <= 1'b0;
            start_rejected_sticky<= 1'b0;
            writer_done_sticky   <= 1'b0;
            writer_error_sticky  <= 1'b0;
            q_data_base_o        <= 32'd0;
            q_scale_base_o       <= 32'd0;
            k_data_base_o        <= 32'd0;
            k_scale_base_o       <= 32'd0;
            v_data_base_o        <= 32'd0;
            v_scale_base_o       <= 32'd0;
            q_token_count_o      <= 32'd0;
            kv_token_count_o     <= 32'd0;
            q_position_base_o    <= 32'd0;
            kv_position_base_o   <= 32'd0;
            o_base_o             <= 32'd0;
            o_capacity_bytes_o   <= 32'd0;
            o_token_stride_bytes_o <= 32'd128;
            o_expected_count_o   <= 32'd0;
            debug_enable_o       <= 1'b0;
            debug_word_index     <= 12'd0;
        end else begin
            job_start_o <= 1'b0;
            fault_clear_o <= 1'b0;
            if (job_done_i)      done_sticky <= 1'b1;
            if (job_error_i)     error_sticky <= 1'b1;
            if (compute_error_i) compute_error_sticky <= 1'b1;
            if (writer_done_i)   writer_done_sticky <= 1'b1;
            if (writer_error_i)  writer_error_sticky <= 1'b1;

            if (avs_write) begin
                case (avs_address)
                    REG_CONTROL: begin
                        if (avs_byteenable[0] && avs_writedata[1]) begin
                            fault_clear_o <= 1'b1;
                            if (!job_done_i)      done_sticky <= 1'b0;
                            if (!job_error_i)     error_sticky <= 1'b0;
                            if (!compute_error_i) compute_error_sticky <= 1'b0;
                            if (!writer_done_i)   writer_done_sticky <= 1'b0;
                            if (!writer_error_i)  writer_error_sticky <= 1'b0;
                            start_rejected_sticky <= 1'b0;
                        end
                        if (avs_byteenable[0] && avs_writedata[0]) begin
                            if (job_ready_i && !job_start_o)
                                job_start_o <= 1'b1;
                            else
                                start_rejected_sticky <= 1'b1;
                        end
                    end
                    REG_Q_DATA_BASE: if (job_ready_i && !job_start_o) q_data_base_o <= ((q_data_base_o & ~byte_mask) | masked_writedata);
                    REG_Q_SCALE_BASE: if (job_ready_i && !job_start_o) q_scale_base_o <= ((q_scale_base_o & ~byte_mask) | masked_writedata);
                    REG_K_DATA_BASE: if (job_ready_i && !job_start_o) k_data_base_o <= ((k_data_base_o & ~byte_mask) | masked_writedata);
                    REG_K_SCALE_BASE: if (job_ready_i && !job_start_o) k_scale_base_o <= ((k_scale_base_o & ~byte_mask) | masked_writedata);
                    REG_V_DATA_BASE: if (job_ready_i && !job_start_o) v_data_base_o <= ((v_data_base_o & ~byte_mask) | masked_writedata);
                    REG_V_SCALE_BASE: if (job_ready_i && !job_start_o) v_scale_base_o <= ((v_scale_base_o & ~byte_mask) | masked_writedata);
                    REG_Q_TOKEN_COUNT: if (job_ready_i && !job_start_o) q_token_count_o <= ((q_token_count_o & ~byte_mask) | masked_writedata);
                    REG_KV_TOKEN_COUNT: if (job_ready_i && !job_start_o) kv_token_count_o <= ((kv_token_count_o & ~byte_mask) | masked_writedata);
                    REG_Q_POSITION: if (job_ready_i && !job_start_o) q_position_base_o <= ((q_position_base_o & ~byte_mask) | masked_writedata);
                    REG_KV_POSITION: if (job_ready_i && !job_start_o) kv_position_base_o <= ((kv_position_base_o & ~byte_mask) | masked_writedata);
                    REG_DEBUG_CONTROL: if (avs_byteenable[0] && job_ready_i)
                        debug_enable_o <= avs_writedata[0];
                    REG_DEBUG_INDEX: if (job_ready_i && (~|debug_index_merged[31:12]))
                        debug_word_index <= debug_index_merged[11:0];
                    REG_O_BASE: if (job_ready_i && !job_start_o) o_base_o <= ((o_base_o & ~byte_mask) | masked_writedata);
                    REG_O_CAPACITY: if (job_ready_i && !job_start_o) o_capacity_bytes_o <= ((o_capacity_bytes_o & ~byte_mask) | masked_writedata);
                    REG_O_STRIDE: if (job_ready_i && !job_start_o) o_token_stride_bytes_o <= ((o_token_stride_bytes_o & ~byte_mask) | masked_writedata);
                    REG_O_EXPECTED: if (job_ready_i && !job_start_o) o_expected_count_o <= ((o_expected_count_o & ~byte_mask) | masked_writedata);
                    default: ;
                endcase
            end
        end
    end
endmodule
