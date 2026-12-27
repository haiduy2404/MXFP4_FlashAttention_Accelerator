// Board top level for the DE10-Nano: accelerator core, result writer and the HPS system.
module ai_acceleration_top #(parameter bit DUAL_DOT = 1'b1) (
    input               FPGA_CLK1_50,
    input               FPGA_CLK2_50,
    input               FPGA_CLK3_50,

    inout               HDMI_I2C_SCL,
    inout               HDMI_I2C_SDA,
    inout               HDMI_I2S,
    inout               HDMI_LRCLK,
    inout               HDMI_MCLK,
    inout               HDMI_SCLK,
    output              HDMI_TX_CLK,
    output   [23: 0]    HDMI_TX_D,
    output              HDMI_TX_DE,
    output              HDMI_TX_HS,
    input               HDMI_TX_INT,
    output              HDMI_TX_VS,

    inout               HPS_CONV_USB_N,
    output   [14: 0]    HPS_DDR3_ADDR,
    output   [ 2: 0]    HPS_DDR3_BA,
    output              HPS_DDR3_CAS_N,
    output              HPS_DDR3_CK_N,
    output              HPS_DDR3_CK_P,
    output              HPS_DDR3_CKE,
    output              HPS_DDR3_CS_N,
    output   [ 3: 0]    HPS_DDR3_DM,
    inout    [31: 0]    HPS_DDR3_DQ,
    inout    [ 3: 0]    HPS_DDR3_DQS_N,
    inout    [ 3: 0]    HPS_DDR3_DQS_P,
    output              HPS_DDR3_ODT,
    output              HPS_DDR3_RAS_N,
    output              HPS_DDR3_RESET_N,
    input               HPS_DDR3_RZQ,
    output              HPS_DDR3_WE_N,
    output              HPS_ENET_GTX_CLK,
    inout               HPS_ENET_INT_N,
    output              HPS_ENET_MDC,
    inout               HPS_ENET_MDIO,
    input               HPS_ENET_RX_CLK,
    input    [ 3: 0]    HPS_ENET_RX_DATA,
    input               HPS_ENET_RX_DV,
    output   [ 3: 0]    HPS_ENET_TX_DATA,
    output              HPS_ENET_TX_EN,
    inout               HPS_GSENSOR_INT,
    inout               HPS_I2C0_SCLK,
    inout               HPS_I2C0_SDAT,
    inout               HPS_I2C1_SCLK,
    inout               HPS_I2C1_SDAT,
    inout               HPS_KEY,
    inout               HPS_LED,
    inout               HPS_LTC_GPIO,
    output              HPS_SD_CLK,
    inout               HPS_SD_CMD,
    inout    [ 3: 0]    HPS_SD_DATA,
    output              HPS_SPIM_CLK,
    input               HPS_SPIM_MISO,
    output              HPS_SPIM_MOSI,
    inout               HPS_SPIM_SS,
    input               HPS_UART_RX,
    output              HPS_UART_TX,
    input               HPS_USB_CLKOUT,
    inout    [ 7: 0]    HPS_USB_DATA,
    input               HPS_USB_DIR,
    input               HPS_USB_NXT,
    output              HPS_USB_STP,

    input    [ 1: 0]    KEY,

    output   [ 7: 0]    LED,

    input    [ 3: 0]    SW
);

    wire [31:0] dma_address, dma_byteenable;
    wire [7:0] dma_burstcount;
    wire dma_read, dma_waitrequest, dma_readdatavalid;
    wire [255:0] dma_readdata;

    wire [31:0] writer_address, writer_byteenable;
    wire [255:0] writer_writedata;
    wire writer_write, writer_burstcount, writer_waitrequest;
    wire writer_busy, writer_done, writer_error;
    wire [31:0] writer_error_addr, writer_result_count;

    wire [31:0] bus_address, bus_byteenable;
    wire [255:0] bus_writedata;
    wire bus_read, bus_write, bus_waitrequest;
    wire [255:0] bus_readdata;
    wire bus_readdatavalid;

    wire flash_job_ready, flash_job_busy, flash_job_done, flash_job_error;
    wire job_ready, job_busy, job_done, job_error, compute_error;

    wire result_valid, result_ready;
    wire [31:0] result_q_idx;
    wire [1023:0] result_bf16;
    wire [31:0] result_q_local;

    wire qk_overflow, softmax_shift_overflow, softmax_subtract_overflow;
    logic qk_overflow_latched, softmax_shift_latched, softmax_subtract_latched;
    wire numeric_overflow = qk_overflow_latched | softmax_shift_latched |
                            softmax_subtract_latched;
    wire hps_reset_n;
    wire csr_job_start, csr_fault_clear;
    wire [31:0] csr_q_data_base, csr_q_scale_base;
    wire [31:0] csr_k_data_base, csr_k_scale_base;
    wire [31:0] csr_v_data_base, csr_v_scale_base;
    wire [31:0] csr_q_token_count, csr_kv_token_count;
    wire [31:0] csr_q_position_base, csr_kv_position_base;
    wire [31:0] csr_o_base, csr_o_capacity, csr_o_stride, csr_o_expected;
    wire raw_reset_n = KEY[1] && hps_reset_n;
    (* async_reg = "true" *) logic [1:0] reset_sync;
    always_ff @(posedge FPGA_CLK1_50 or negedge raw_reset_n) begin
        if(!raw_reset_n) reset_sync<=2'b00;
        else reset_sync<={reset_sync[0],1'b1};
    end
    wire flash_reset_n=reset_sync[1];
    logic done_latched, error_latched;

    logic job_active, compute_done_seen, writer_done_seen, fault_latched;
    wire flash_drain_idle,drain_safe;
    logic [34:0] expected_contexts;
    logic group_config_ok;
    cla_adder #(.WIDTH(35)) u_expected_contexts(
        .A({csr_q_token_count,3'b000}),.B(~{3'b000,csr_q_token_count}),.Cin(1'b1),.Sum(expected_contexts),.Cout());
    assign group_config_ok=(|csr_q_token_count) && (|csr_kv_token_count) &&
        expected_contexts=={3'b000,csr_o_expected};
    wire invalid_group_start=csr_job_start && job_ready && !group_config_ok;
    wire start_engines=csr_job_start && job_ready && group_config_ok;
    assign job_ready=flash_job_ready && !job_active && !writer_busy && !fault_latched;
    assign job_busy=job_active || (fault_latched ? !drain_safe : (flash_job_busy || writer_busy));
    assign job_error=invalid_group_start || (job_active && (flash_job_error || writer_error || compute_error));
    assign job_done=job_active && (compute_done_seen || flash_job_done) &&
        (writer_done_seen || writer_done) && !fault_latched && !job_error;
    assign result_q_local=result_q_idx;
    assign LED[0] = job_busy;

    always_ff @(posedge FPGA_CLK1_50 or negedge flash_reset_n) begin
        if (!flash_reset_n) begin
            job_active        <= 1'b0;
            compute_done_seen <= 1'b0;
            writer_done_seen <= 1'b0;
            fault_latched     <= 1'b0;
            done_latched      <= 1'b0;
            error_latched     <= 1'b0;
        end else begin
            if (job_error) begin
                job_active<=1'b0;
                compute_done_seen<=1'b0;
                writer_done_seen<=1'b0;
                done_latched<=1'b0;
                error_latched<=1'b1;
                fault_latched<=1'b1;
            end else if (fault_latched) begin
                if(csr_fault_clear && drain_safe) begin
                    fault_latched<=1'b0;
                    error_latched<=1'b0;
                end
            end else if (start_engines) begin
                job_active<=1'b1;
                compute_done_seen<=1'b0;
                writer_done_seen<=1'b0;
                done_latched<=1'b0;
                error_latched<=1'b0;
            end else if (job_active) begin
                if(flash_job_done) compute_done_seen<=1'b1;
                if(writer_done) writer_done_seen<=1'b1;
                if(job_done) begin job_active<=1'b0;done_latched<=1'b1;end
            end
        end
    end

    always_ff @(posedge FPGA_CLK1_50 or negedge flash_reset_n) begin
        if (!flash_reset_n) begin
            qk_overflow_latched <= 1'b0;
            softmax_shift_latched <= 1'b0;
            softmax_subtract_latched <= 1'b0;
        end else begin
            qk_overflow_latched <= qk_overflow_latched | qk_overflow;
            softmax_shift_latched <= softmax_shift_latched | softmax_shift_overflow;
            softmax_subtract_latched <= softmax_subtract_latched | softmax_subtract_overflow;
        end
    end

    assign LED[1] = done_latched;
    assign LED[2] = error_latched;
    assign LED[3] = qk_overflow_latched;
    assign LED[4] = softmax_shift_latched;
    assign LED[5] = softmax_subtract_latched;
    assign LED[7:6] = 2'b00;

    avalon_result_writer u_result_writer (
        .clk(FPGA_CLK1_50), .rst_n(flash_reset_n),
        .start_i(start_engines), .abort_i(fault_latched),
        .o_base_i(csr_o_base),
        .o_capacity_bytes_i(csr_o_capacity),
        .o_token_stride_bytes_i(csr_o_stride),
        .o_expected_count_i(csr_o_expected),
        .result_valid_i(result_valid),
        .result_ready_o(result_ready),
        .result_q_idx_i(result_q_local),
        .result_bf16_i(result_bf16),
        .avm_address_o(writer_address),
        .avm_write_o(writer_write),
        .avm_writedata_o(writer_writedata),
        .avm_byteenable_o(writer_byteenable),
        .avm_burstcount_o(writer_burstcount),
        .avm_waitrequest_i(writer_waitrequest),
        .writer_busy_o(writer_busy),
        .writer_done_o(writer_done),
        .writer_error_o(writer_error),
        .writer_error_addr_o(writer_error_addr),
        .writer_result_count_o(writer_result_count)
    );

    typedef enum logic [1:0] {OWN_IDLE, OWN_READ_WAIT, OWN_WRITE_WAIT} owner_t;
    owner_t owner;
    logic [4:0] read_outstanding;
    assign drain_safe=flash_drain_idle && !writer_busy && owner==OWN_IDLE &&
        read_outstanding==0 && !bus_read && !bus_write;
    logic [4:0] read_inc, read_dec;
    wire [3:0] bus_burstcount;
    logic grant_read, grant_write;
    logic read_accepted;
    assign bus_burstcount = grant_write ? 4'd1 : dma_burstcount[3:0];
    cla_adder #(.WIDTH(5)) u_read_inc (.A(read_outstanding), .B(read_accepted ? {1'b0,bus_burstcount} : 5'd0), .Cin(1'b0), .Sum(read_inc), .Cout());
    cla_adder #(.WIDTH(5)) u_read_dec (.A(read_inc), .B(bus_readdatavalid ? 5'h1f : 5'd0), .Cin(1'b0), .Sum(read_dec), .Cout());

    always_comb begin
        grant_read = 1'b0;
        grant_write = 1'b0;
        case (owner)
            OWN_READ_WAIT:  grant_read = 1'b1;
            OWN_WRITE_WAIT: grant_write = 1'b1;
            default: begin
                if (dma_read) grant_read = 1'b1;
                else if (!read_outstanding && writer_write)
                    grant_write = 1'b1;
            end
        endcase
    end

    assign bus_read       = grant_read && dma_read;
    assign bus_write      = grant_write && writer_write;
    assign bus_address    = grant_write ? writer_address : dma_address;
    assign bus_byteenable = grant_write ? writer_byteenable : dma_byteenable;
    assign bus_writedata  = writer_writedata;
    assign dma_waitrequest    = grant_read ? bus_waitrequest : 1'b1;
    assign writer_waitrequest = grant_write ? bus_waitrequest : 1'b1;
    assign dma_readdata       = bus_readdata;
    assign dma_readdatavalid  = bus_readdatavalid;
    assign read_accepted = bus_read && !bus_waitrequest;

    always_ff @(posedge FPGA_CLK1_50 or negedge flash_reset_n) begin
        if (!flash_reset_n) begin
            owner <= OWN_IDLE;
            read_outstanding <= '0;
        end else begin
            read_outstanding <= read_dec;
            case (owner)
                OWN_IDLE: begin
                    if (grant_read && bus_read && bus_waitrequest)
                        owner <= OWN_READ_WAIT;
                    else if (grant_write && bus_write && bus_waitrequest)
                        owner <= OWN_WRITE_WAIT;
                end
                OWN_READ_WAIT:
                    if (bus_read && !bus_waitrequest) owner <= OWN_IDLE;
                OWN_WRITE_WAIT:
                    if (bus_write && !bus_waitrequest) owner <= OWN_IDLE;
                default: owner <= OWN_IDLE;
            endcase
        end
    end

    wire debug_rd_en, debug_rd_valid;
    wire [11:0] debug_rd_word_addr, debug_capture_count;
    wire [31:0] debug_rd_data;
    wire [23:0] flash_perf_events;
    logic [23:0] perf_events;
    always_comb begin
        perf_events = flash_perf_events;
        perf_events[0] = 1'b1;
        perf_events[7] = writer_busy;
        perf_events[15] = writer_write && writer_waitrequest;
        perf_events[20] = read_outstanding && !bus_readdatavalid;
        perf_events[21] = bus_write && !bus_waitrequest;
        perf_events[22] = read_accepted;
    end
    attention_perf_counter u_perf (
        .clk(FPGA_CLK1_50), .rst_n(flash_reset_n),
        .start_i(start_engines),
        .active_i(job_active && !error_latched),
        .snapshot_i(done_latched && !error_latched && !job_active),
        .events_i(perf_events),
        .rd_en_i(debug_rd_en), .rd_addr_i(debug_rd_word_addr),
        .rd_data_o(debug_rd_data), .rd_valid_o(debug_rd_valid),
        .capture_count_o(debug_capture_count)
    );

    flash_attention_top #(.BR(16), .BC(64), .Q_AW(32), .DUAL_DOT(DUAL_DOT), .GROUPED_GQA(1'b1)) u_flash (
        .clk(FPGA_CLK1_50), .rst_n(flash_reset_n),
        .job_start_i(start_engines), .abort_i(fault_latched), .drain_idle_o(flash_drain_idle),
        .job_ready_o(flash_job_ready), .job_busy_o(flash_job_busy),
        .job_done_o(flash_job_done), .job_error_o(flash_job_error),
        .q_data_base_i(csr_q_data_base), .q_scale_base_i(csr_q_scale_base),
        .k_data_base_i(csr_k_data_base), .k_scale_base_i(csr_k_scale_base),
        .v_data_base_i(csr_v_data_base), .v_scale_base_i(csr_v_scale_base),
        .q_token_count_i(csr_q_token_count), .kv_token_count_i(csr_kv_token_count),
        .q_position_base_i(csr_q_position_base), .kv_position_base_i(csr_kv_position_base),
        .avm_read_address_o(dma_address),
        .avm_read_byteenable_o(dma_byteenable),
        .avm_read_burstcount_o(dma_burstcount),
        .avm_read_o(dma_read),
        .avm_read_waitrequest_i(dma_waitrequest),
        .avm_readdata_i(dma_readdata),
        .avm_readdatavalid_i(dma_readdatavalid),
        .compute_error_o(compute_error),
        .qk_overflow_o(qk_overflow),
        .softmax_shift_overflow_o(softmax_shift_overflow),
        .softmax_subtract_overflow_o(softmax_subtract_overflow),
        .score_valid_o(), .score_ready_i(1'b1),
        .score_q_idx_o(), .score_k_idx_o(),
        .score_data_o(), .score_scale_o(), .score_bf16_o(),
        .result_valid_o(result_valid),
        .result_ready_i(result_ready),
        .result_q_idx_o(result_q_idx),
        .result_bf16_o(result_bf16),
        .perf_events_o(flash_perf_events)
    );

    soc_system u_soc (
        .control_conduit_job_start(csr_job_start),
        .control_conduit_fault_clear(csr_fault_clear),
        .control_conduit_job_busy(job_busy),
        .control_conduit_job_done(job_done),
        .control_conduit_job_error(job_error),
        .control_conduit_job_ready(job_ready),
        .control_conduit_compute_error(compute_error),
        .control_conduit_debug_enable(),
        .control_conduit_debug_rd_en(debug_rd_en),
        .control_conduit_debug_rd_word_addr(debug_rd_word_addr),
        .control_conduit_debug_rd_data(debug_rd_data),
        .control_conduit_debug_rd_valid(debug_rd_valid),
        .control_conduit_debug_capture_count(debug_capture_count),
        .control_conduit_debug_overflow(numeric_overflow),
        .control_conduit_q_data_base(csr_q_data_base),
        .control_conduit_q_scale_base(csr_q_scale_base),
        .control_conduit_k_data_base(csr_k_data_base),
        .control_conduit_k_scale_base(csr_k_scale_base),
        .control_conduit_v_data_base(csr_v_data_base),
        .control_conduit_v_scale_base(csr_v_scale_base),
        .control_conduit_q_token_count(csr_q_token_count),
        .control_conduit_kv_token_count(csr_kv_token_count),
        .control_conduit_q_position_base(csr_q_position_base),
        .control_conduit_kv_position_base(csr_kv_position_base),
        .control_conduit_o_base(csr_o_base),
        .control_conduit_o_capacity_bytes(csr_o_capacity),
        .control_conduit_o_token_stride_bytes(csr_o_stride),
        .control_conduit_o_expected_count(csr_o_expected),
        .control_conduit_writer_busy(writer_busy),
        .control_conduit_writer_done(writer_done),
        .control_conduit_writer_error(writer_error),
        .control_conduit_writer_error_addr(writer_error_addr),
        .control_conduit_writer_result_count(writer_result_count),
        .button_pio_external_connection_export(KEY),
        .clk_clk(FPGA_CLK1_50),
        .dipsw_pio_external_connection_export(SW),
        .hps_0_f2h_cold_reset_req_reset_n(1'b1),
        .hps_0_f2h_debug_reset_req_reset_n(1'b1),
        .hps_0_f2h_stm_hw_events_stm_hwevents(28'b0),
        .hps_0_f2h_warm_reset_req_reset_n(1'b1),
        .hps_0_h2f_reset_reset_n(hps_reset_n),
        .hps_0_hps_io_hps_io_emac1_inst_TX_CLK(HPS_ENET_GTX_CLK),
        .hps_0_hps_io_hps_io_emac1_inst_TXD0(HPS_ENET_TX_DATA[0]),
        .hps_0_hps_io_hps_io_emac1_inst_TXD1(HPS_ENET_TX_DATA[1]),
        .hps_0_hps_io_hps_io_emac1_inst_TXD2(HPS_ENET_TX_DATA[2]),
        .hps_0_hps_io_hps_io_emac1_inst_TXD3(HPS_ENET_TX_DATA[3]),
        .hps_0_hps_io_hps_io_emac1_inst_RXD0(HPS_ENET_RX_DATA[0]),
        .hps_0_hps_io_hps_io_emac1_inst_MDIO(HPS_ENET_MDIO),
        .hps_0_hps_io_hps_io_emac1_inst_MDC(HPS_ENET_MDC),
        .hps_0_hps_io_hps_io_emac1_inst_RX_CTL(HPS_ENET_RX_DV),
        .hps_0_hps_io_hps_io_emac1_inst_TX_CTL(HPS_ENET_TX_EN),
        .hps_0_hps_io_hps_io_emac1_inst_RX_CLK(HPS_ENET_RX_CLK),
        .hps_0_hps_io_hps_io_emac1_inst_RXD1(HPS_ENET_RX_DATA[1]),
        .hps_0_hps_io_hps_io_emac1_inst_RXD2(HPS_ENET_RX_DATA[2]),
        .hps_0_hps_io_hps_io_emac1_inst_RXD3(HPS_ENET_RX_DATA[3]),
        .hps_0_hps_io_hps_io_sdio_inst_CMD(HPS_SD_CMD),
        .hps_0_hps_io_hps_io_sdio_inst_D0(HPS_SD_DATA[0]),
        .hps_0_hps_io_hps_io_sdio_inst_D1(HPS_SD_DATA[1]),
        .hps_0_hps_io_hps_io_sdio_inst_CLK(HPS_SD_CLK),
        .hps_0_hps_io_hps_io_sdio_inst_D2(HPS_SD_DATA[2]),
        .hps_0_hps_io_hps_io_sdio_inst_D3(HPS_SD_DATA[3]),
        .hps_0_hps_io_hps_io_usb1_inst_D0(HPS_USB_DATA[0]),
        .hps_0_hps_io_hps_io_usb1_inst_D1(HPS_USB_DATA[1]),
        .hps_0_hps_io_hps_io_usb1_inst_D2(HPS_USB_DATA[2]),
        .hps_0_hps_io_hps_io_usb1_inst_D3(HPS_USB_DATA[3]),
        .hps_0_hps_io_hps_io_usb1_inst_D4(HPS_USB_DATA[4]),
        .hps_0_hps_io_hps_io_usb1_inst_D5(HPS_USB_DATA[5]),
        .hps_0_hps_io_hps_io_usb1_inst_D6(HPS_USB_DATA[6]),
        .hps_0_hps_io_hps_io_usb1_inst_D7(HPS_USB_DATA[7]),
        .hps_0_hps_io_hps_io_usb1_inst_CLK(HPS_USB_CLKOUT),
        .hps_0_hps_io_hps_io_usb1_inst_STP(HPS_USB_STP),
        .hps_0_hps_io_hps_io_usb1_inst_DIR(HPS_USB_DIR),
        .hps_0_hps_io_hps_io_usb1_inst_NXT(HPS_USB_NXT),
        .hps_0_hps_io_hps_io_spim1_inst_CLK(HPS_SPIM_CLK),
        .hps_0_hps_io_hps_io_spim1_inst_MOSI(HPS_SPIM_MOSI),
        .hps_0_hps_io_hps_io_spim1_inst_MISO(HPS_SPIM_MISO),
        .hps_0_hps_io_hps_io_spim1_inst_SS0(HPS_SPIM_SS),
        .hps_0_hps_io_hps_io_uart0_inst_RX(HPS_UART_RX),
        .hps_0_hps_io_hps_io_uart0_inst_TX(HPS_UART_TX),
        .hps_0_hps_io_hps_io_i2c0_inst_SDA(HPS_I2C0_SDAT),
        .hps_0_hps_io_hps_io_i2c0_inst_SCL(HPS_I2C0_SCLK),
        .hps_0_hps_io_hps_io_i2c1_inst_SDA(HPS_I2C1_SDAT),
        .hps_0_hps_io_hps_io_i2c1_inst_SCL(HPS_I2C1_SCLK),
        .hps_0_hps_io_hps_io_gpio_inst_GPIO09(HPS_CONV_USB_N),
        .hps_0_hps_io_hps_io_gpio_inst_GPIO35(HPS_ENET_INT_N),
        .hps_0_hps_io_hps_io_gpio_inst_GPIO40(HPS_LTC_GPIO),
        .hps_0_hps_io_hps_io_gpio_inst_GPIO53(HPS_LED),
        .hps_0_hps_io_hps_io_gpio_inst_GPIO54(HPS_KEY),
        .hps_0_hps_io_hps_io_gpio_inst_GPIO61(HPS_GSENSOR_INT),
        .led_pio_external_connection_export(),
        .memory_mem_a(HPS_DDR3_ADDR),
        .memory_mem_ba(HPS_DDR3_BA),
        .memory_mem_ck(HPS_DDR3_CK_P),
        .memory_mem_ck_n(HPS_DDR3_CK_N),
        .memory_mem_cke(HPS_DDR3_CKE),
        .memory_mem_cs_n(HPS_DDR3_CS_N),
        .memory_mem_ras_n(HPS_DDR3_RAS_N),
        .memory_mem_cas_n(HPS_DDR3_CAS_N),
        .memory_mem_we_n(HPS_DDR3_WE_N),
        .memory_mem_reset_n(HPS_DDR3_RESET_N),
        .memory_mem_dq(HPS_DDR3_DQ),
        .memory_mem_dqs(HPS_DDR3_DQS_P),
        .memory_mem_dqs_n(HPS_DDR3_DQS_N),
        .memory_mem_odt(HPS_DDR3_ODT),
        .memory_mem_dm(HPS_DDR3_DM),
        .memory_oct_rzqin(HPS_DDR3_RZQ),
        .reset_reset_n(KEY[1]),
        .dma_bridge_slave_waitrequest(bus_waitrequest),
        .dma_bridge_slave_readdata(bus_readdata),
        .dma_bridge_slave_readdatavalid(bus_readdatavalid),
        .dma_bridge_slave_burstcount(bus_burstcount),
        .dma_bridge_slave_writedata(bus_writedata),
        .dma_bridge_slave_address(bus_address),
        .dma_bridge_slave_write(bus_write),
        .dma_bridge_slave_read(bus_read),
        .dma_bridge_slave_byteenable(bus_byteenable),
        .dma_bridge_slave_debugaccess(1'b0)
    );

endmodule

// Counts 24 events during a job for performance measurement.
module attention_perf_counter (
    input logic clk, rst_n, start_i, active_i, snapshot_i,
    input logic [23:0] events_i,
    input logic rd_en_i,
    input logic [11:0] rd_addr_i,
    output logic [31:0] rd_data_o,
    output logic rd_valid_o,
    output logic [11:0] capture_count_o
);
    logic [31:0] count [0:23];
    genvar g;
    generate
    for (g=0; g<24; g=g+1) begin : GEN_COUNTER
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n)
                count[g] <= 32'd0;
            else if (start_i)
                count[g] <= 32'd0;
            else if (active_i && events_i[g])
                count[g] <= count[g] + 1'b1;
        end
    end
    endgenerate
    assign capture_count_o = snapshot_i ? 12'd25 : 12'd0;
    always_comb begin
        rd_data_o = 32'd0;
        rd_valid_o = 1'b0;
        if (rd_en_i) begin
            if (rd_addr_i == 12'd24) begin
                rd_data_o = 32'h42574d32;
                rd_valid_o = 1'b1;
            end else if (snapshot_i && rd_addr_i < 12'd24) begin
                rd_data_o = count[rd_addr_i[4:0]];
                rd_valid_o = 1'b1;
            end
        end
    end
endmodule
