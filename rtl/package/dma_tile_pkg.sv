`ifndef DMA_TILE_PKG_SV
`define DMA_TILE_PKG_SV

// Tile sizes and shared types.
package dma_tile_pkg;

    localparam int unsigned HEAD_DIM       = 64;
    localparam int unsigned Q_HEADS        = 14;
    localparam int unsigned KV_HEADS       = 2;
    localparam int unsigned GQA_GROUP_SIZE = Q_HEADS / KV_HEADS;

    localparam int unsigned BR = 16;
    localparam int unsigned BC = 64;

    localparam int unsigned MXFP4_BLOCK_SIZE = 32;
    localparam int unsigned FP4_BITS         = 4;
    localparam int unsigned SCALE_BITS       = 8;

    localparam int unsigned FP4_BYTES_PER_TOKEN =
        (HEAD_DIM * FP4_BITS) / 8;
    localparam int unsigned SCALE_BYTES_PER_TOKEN =
        (HEAD_DIM / MXFP4_BLOCK_SIZE) * (SCALE_BITS / 8);

    localparam int unsigned Q_DATA_TILE_BYTES  = BR * FP4_BYTES_PER_TOKEN;
    localparam int unsigned Q_SCALE_TILE_BYTES = BR * SCALE_BYTES_PER_TOKEN;
    localparam int unsigned KV_DATA_TILE_BYTES = BC * FP4_BYTES_PER_TOKEN;
    localparam int unsigned KV_SCALE_TILE_BYTES= BC * SCALE_BYTES_PER_TOKEN;

    localparam int unsigned DMA_ADDR_WIDTH       = 32;
    localparam int unsigned DMA_BYTE_COUNT_WIDTH = 32;
    localparam int unsigned DMA_DST_OFFSET_WIDTH = $clog2(BC);

    localparam int unsigned TILE_DATA_WIDTH  = HEAD_DIM * FP4_BITS;
    localparam int unsigned TILE_SCALE_WIDTH =
        (HEAD_DIM / MXFP4_BLOCK_SIZE) * SCALE_BITS;

    typedef enum logic [1:0] {
        TENSOR_Q        = 2'd0,
        TENSOR_K        = 2'd1,
        TENSOR_V        = 2'd2,
        TENSOR_Q2       = 2'd3
    } tensor_sel_t;

    typedef enum logic {
        DATA_FP4  = 1'b0,
        SCALE_E8M0 = 1'b1
    } data_type_t;

    typedef struct packed {
        logic [DMA_ADDR_WIDTH-1:0]       src_addr;
        logic [DMA_BYTE_COUNT_WIDTH-1:0] byte_count;
        tensor_sel_t                      tensor_sel;
        data_type_t                       data_type;
        logic [DMA_DST_OFFSET_WIDTH-1:0] dst_offset;
    } dma_read_cmd_t;

    typedef enum logic [2:0] {
        DMA_ERR_NONE       = 3'd0,
        DMA_ERR_ZERO_LEN   = 3'd1,
        DMA_ERR_BAD_TENSOR = 3'd2,
        DMA_ERR_BAD_LENGTH = 3'd3,
        DMA_ERR_DST_RANGE  = 3'd4,
        DMA_ERR_BUS        = 3'd5,
        DMA_ERR_OTHER      = 3'd7
    } dma_error_code_t;

endpackage : dma_tile_pkg

`endif
