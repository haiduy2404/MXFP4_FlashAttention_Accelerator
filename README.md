# MXFP4 FlashAttention Accelerator on FPGA

An attention circuit based on the FlashAttention algorithm, written in SystemVerilog and running on a DE10-Nano board (Cyclone V SoC). It takes Q, K and V in MXFP4 (4-bit) format, returns O in BF16, and never stores the full score matrix. Tested with the Qwen2.5-0.5B-Instruct model.

## How it works

Q, K and V are stored in DDR3 and loaded into on-chip memory one tile at a time. Each row of scores goes through three steps:

1. **Collect:** computes the scores with 128 E2M1 multipliers and Wallace trees, and finds the row maximum.
2. **EXP:** computes the exponential with a degree-5 Taylor polynomial, 18 pipeline stages.
3. **PV:** multiplies by V and accumulates, using 32 BF16 multipliers and 32 BF16 adders.

Each step has its own hardware, so the three steps overlap. After the last tile, the circuit computes 1/l by Newton-Raphson and multiplies it in to get O.

PV needs at least 2 clock cycles per score, so it is the slowest step. Measured on the board with long sequences, the whole block takes about 2.7 - 2.8 cycles per score.

## Starting from a 4-bit multiplier

An E2M1 number has 4 bits: 1 sign, 2 exponent and 1 mantissa bit. The decoder multiplies the value by 2 to get an integer from 0 to 12.

![E2M1 decoder](docs/rtl_layout/e2m1_mul/E2M1_decode.png)

The two integers are multiplied using 16 AND gates, 10 full adders and one 4-bit CLA.

![4-bit unsigned multiplier](docs/rtl_layout/e2m1_mul/4bit_unsignedmul.png)

The sign of the product is the XOR of the two signs. If it is negative, the bits are inverted and 1 is added, giving a 9-bit signed product.

![E2M1 multiplier](docs/rtl_layout/e2m1_mul/e2m1_mul.png)

The score unit runs 128 of these multipliers in parallel.

## Results

| Item | Value |
|---|---|
| Clock | 50 MHz, timing met at all corners |
| ALM | 28,166 / 41,910 (67%) |
| M10K | 75 / 553 (14%) |
| DSP | 0 / 112 |
| RTL simulation vs board, bit by bit | 3,650,304 BF16 values, no mismatch |
| Errors and resets during a job | 72 cases, recovered in all of them |
| Bugs added to the RTL to test the checker | 18 bugs, all caught |

Time for one attention layer, measured from START to DONE, compared with a NEON C version on the ARM Cortex-A9 of the same chip:

| | FPGA 50 MHz | ARM 1 core | ARM 2 cores |
|---|---|---|---|
| Decode, 1024 keys | 1.02 ms | 4.45 ms | 2.50 ms |
| Prefill, 512 tokens | 102.6 ms | 549.6 ms | 279.4 ms |

Q, K and V were already in DDR3 before timing started. The ARM code uses float32, the FPGA uses MXFP4.

## Limits

- Only attention is accelerated. The rest of the model runs on a PC.
- MXFP4 adds error compared with the original model.
- Power was not measured.

## Folders

**`docs/rtl_layout/`**: circuit drawings, from small blocks up. One drawing also has its draw.io file.

| Folder | Circuit | RTL file in `rtl/` |
|---|---|---|
| [`basic_module`](docs/rtl_layout/basic_module/) | 1-bit full adder, 4-bit CLA, comparator, shifters | `fa.sv`, `cla_32bit.sv`, `comparator.sv`, `sll64.sv`, `srl32.sv`, `sra32.sv` |
| [`e2m1_mul`](docs/rtl_layout/e2m1_mul/) | Decoder, 4-bit unsigned multiplier, sign | `e2m1_mul.sv` |
| [`bf16_add_sub`](docs/rtl_layout/bf16_add_sub/) | Exponent compare, mantissa select and align, sign, normalize, round | `bf16_add_sub.sv` |
| [`bf16_mul`](docs/rtl_layout/bf16_mul/) | 8x8 Wallace tree and BF16 multiplier | `bf16_mul.sv` |
| [`mxfp4_to_bf16`](docs/rtl_layout/mxfp4_to_bf16/) | One E2M1 element with its scale to BF16 | `mxfp4_to_bf16.sv` |
| [`int32_to_bf16`](docs/rtl_layout/int32_to_bf16/) | Absolute value, leading one, rounding, result select | `int32_to_bf16.sv` |

**`rtl/`**: all RTL of the design. The board top level is `ai_acceleration_top.sv`, the accelerator core is `flash_attention_top.sv`.

| Folder | File | Content |
|---|---|---|
| `package/` | `dma_tile_pkg.sv` | Tile sizes and shared types |
| `basic_module/` | `fa.sv`, `cla_32bit.sv`, `cla_adder.sv`, `comparator.sv`, `sll64.sv`, `srl32.sv`, `sra32.sv` | Add, compare, shift |
| `core_module/product_score/` | `e2m1_mul.sv` | Multiplies two E2M1 numbers |
| | `qk_dot_product.sv` | 64-element dot product, Wallace tree, scale alignment |
| | `dual_qk_score_add.sv` | Adds the two parts of a score |
| | `compare_scale_score.sv` | Compares two scales, gives the shift amount |
| `core_module/transformer/` | `int32_to_bf16.sv` | Integer to BF16 |
| `core_module/mxfp4_conversion/` | `mxfp4_to_bf16.sv` | MXFP4 to BF16 |
| `core_module/onlinesoftmax_score/` | `bf16_add_sub.sv`, `bf16_mul.sv` | BF16 add, subtract and multiply |
| | `bf16_exp_taylor5.sv` | Exponential |
| | `softmax_scale_compare.sv` | Aligns the scale of a score and the maximum |
| `core_module/attention_output/` | `attention_output_normalize.sv` | Reciprocal and normalization of O |
| `control/` | `attention_compute.sv` | Connects controller and datapath |
| | `attention_compute_controller.sv` | State machines of the three steps |
| | `attention_compute_datapath.sv` | Datapath of Collect, EXP and PV |
| `memory_subsystem/` | `avalon_dma_reader.sv`, `avalon_result_writer.sv` | DDR3 read and write over Avalon-MM |
| | `tile_buffer.sv`, `tile_scheduler.sv` | Tile memory and loading order |
| | `attention_control_csr.sv` | Control and status registers |
| `top/` | `flash_attention_top.sv`, `ai_acceleration_top.sv` | Accelerator core and board top level |

**`quartus/`** and **`platform_designer/`**: Quartus Prime 20.1 project for the DE10-Nano and the HPS system `soc_system.qsys`. Open `quartus/ai_acceleration.qpf` and compile. Quartus generates `soc_system` from the `.qsys` file.

**`results/`**: Quartus resource and timing summaries, and the results of the bug tests. Two bugs that were missed in `rtl_mutation.json` are caught in `rtl_mutation_extra.json` after adding more test cases.

## Tools

SystemVerilog, Quartus Prime 20.1, Platform Designer, QuestaSim, Python, C.
