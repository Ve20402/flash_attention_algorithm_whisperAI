# FlashAttention FPGA accelerator for Whisper encoder attention

This project implements a tiled, fixed-point FPGA accelerator for self-attention in the Whisper encoder. It covers the full development process, from a software reference and SystemC/TLM virtual platform to a hand-written VHDL design, UVM verification, and testing on a Zynq FPGA board.

The accelerator handles the attention operation within Whisper. Python and C/C++ code prepare the input tensors, check numerical accuracy, and connect the hardware to the transcription workflow.

## What the design does

For each attention head, the accelerator reads Q, K, and V in tiles, computes attention scores with an online softmax, and accumulates the weighted V output. Processing tiles lets it avoid storing the full attention matrix. The VHDL design uses fixed-point arithmetic, local memories, pipelined computation, and AXI4-Stream interfaces for input and output.

The design has been tested on a Zybo Z7-10 board, including the Linux drivers and the software used to control the accelerator. The board setup works as expected.

Different stages use different configurations. UVM regression uses small parameterized cases, the RTL test with real Whisper data uses one head with the full 1,500-row K/V context, and the board software targets a full eight-head encoder layer. Keep these differences in mind when comparing results.

## Development and validation flow

1. **Software and ESL:** `esl/final_app.py` loads Whisper Base and replaces encoder self-attention with the fixed-point virtual platform for comparison. The C++ reference and SystemC/TLM platform model the CPU, DMA, interconnect, memory, and accelerator. An HLS-style prototype in `esl/hls_deo/` was used to explore the algorithm and architecture. The final VHDL implementation was written separately.
2. **RTL:** `rtl/hdl/` contains the VHDL accelerator, including the stream wrapper, control logic, datapath, memories, and exponential and reciprocal lookup tables. VHDL testbenches are in `rtl/tb/`, and `rtl/script/build_project.tcl` builds and packages the IP in Vivado. A bare-metal Zynq test application and reference vectors are in `rtl/software/`.
3. **Verification:** `uvm/` contains the SystemVerilog/UVM testbench. Master and slave agents drive and monitor the AXI4-Stream interfaces, while a reference model and scoreboard check the results. Tests cover protocol behavior, randomized timing, input and output stalls, and reset during computation.
4. **Board software:** `driver/driver/` contains the tested Linux platform driver, which uses DMA, GPIO, and a `/dev/fa_axis` device. The C application in `driver/app/test/` prepares the input stream, starts the accelerator, and compares its output with a golden file. The board script and bitstream are in `driver/run_fa.sh` and `driver/bitstream/`. To use this setup on another system, match the FPGA image, device tree, and kernel to the target board.

## Repository map

| Path | Contents |
| --- | --- |
| `esl/` | Whisper integration, numerical preparation, C++ reference, SystemC/TLM virtual platform, HLS-style prototype |
| `rtl/hdl/`, `rtl/tb/`, `rtl/software/`, `rtl/script/` | VHDL IP, VHDL tests, Zynq application and vectors, Vivado build script |
| `uvm/` | Active UVM environment, test matrix, and reproducible Vivado/XSim launcher |
| `driver/` | Linux driver, C test application, board script, and bitstream |
| `data/` | Sample input and analysis files. Generated tensor data is omitted from Git |
| `docs/` | Detailed project, RTL, verification, and driver documentation |

## Whisper encoder layer RTL

`rtl/hdl/encoder_top.vhd` extends the attention accelerator to one encoder layer. The input is the hidden-state matrix after the audio convolution and positional embedding (or the output of the previous encoder layer).

The processing order follows the [Whisper encoder block](https://github.com/openai/whisper/blob/main/whisper/model.py).

1. Layer normalization and Q, K, V linear projections. Q is scaled by 1/8 and K has no bias.
2. FlashAttention using `top_qkt_v2`, followed by the output projection and addition of the original input.
3. Layer normalization, FC1 (512 to 2048), GELU, FC2 (2048 to 512), and addition of the first residual result.

The default dimensions are those of Whisper Base. External memory holds the weights, activations and intermediate matrices. The RTL transfers and processes small tiles through a shared memory interface. The same linear projection hardware is reused for all six projections. All external words use signed Q6.18, including model weights and biases. The attention result is converted from Q14.34 back to Q6.18.

The audio front end and the final normalization after the complete encoder stack belong outside this layer.

`encoder_top` defaults to `ROWS_G=1500`, `HEADS=8`, `TILE_ROWS=32` and `KV_ROWS=64`. Smaller configurations can use fewer rows and heads, with 64 channels per head and an FFN width four times the model width. The supported ranges for `HEADS`, `TILE_ROWS` and `KV_ROWS` are 1–8, 1–32 and 1–64 respectively. Partial final tiles are supported.

The linear block uses tiles of one row, eight output channels and 64 input channels, with one multiplier and eight partial sums. Each activation may be reused for the eight outputs in the tile.

Layer normalization buffers one input row, calculates the variance with epsilon `1e-5`, and uses iterative integer square root and division. GELU uses the tanh approximation with a constant ROM of 513 samples over `[-8, 8]` and linear interpolation between samples. Outside that interval it approximates GELU by zero or the input, respectively.

The top issues a read or write request to the external memory model. A transfer completes on a rising clock edge when both `mem_req` and `mem_ack` are high. For reads, `mem_rdata` must contain the requested word at that edge. For writes, the memory model stores `mem_wdata`. Consecutive transfers may occur on consecutive edges even if `mem_req` stays high. If acknowledgment is delayed, the request remains stable until it completes.

Each request identifies a tensor and two zero-based indices (`mem_tensor`, `mem_row`, `mem_col`). The tensor identifiers are defined in `encoder_types_pkg.vhd`. Input, output and scratch activations are indexed `[row, channel]`. Linear weights use `[output_channel, input_channel]`, and biases and LayerNorm parameters use `[0, channel]`.

With `R` rows, `C = 64 * HEADS` channels and `F = 4 * C`, the external memory model uses the following matrix shapes.

| Tensor IDs | Shape |
| --- | --- |
| `ID_X`, `ID_Y`, `ID_LN1`, `ID_Q`, `ID_K`, `ID_V`, `ID_ATTN`, `ID_PROJ`, `ID_RES1`, `ID_LN2`, `ID_FF2` | `R × C` |
| `ID_FF1` | `R × F` |
| `ID_LN1_W`, `ID_LN1_B`, `ID_LN2_W`, `ID_LN2_B` | `1 × C` |
| `ID_Q_W`, `ID_K_W`, `ID_V_W`, `ID_OUT_W` | `C × C` |
| `ID_Q_B`, `ID_V_B`, `ID_OUT_B` | `1 × C` |
| `ID_FC1_W`, `ID_FC1_B` | `F × C`, `1 × F` |
| `ID_FC2_W`, `ID_FC2_B` | `C × F`, `1 × C` |

Before starting the layer, preload `ID_X` and the parameter tensors (IDs 12–26). The other tensors are produced during processing. GELU replaces the FC1 result in `ID_FF1` in place. The final result is stored in `ID_Y`.

Assert the active-high `rst` at startup. After reset, a rising edge on `run` starts the layer. `all_done` goes high after the final output write has completed and stays high until the next start or reset.

For VHDL analysis, use VHDL-2008 and the following source order, with the paths relative to `rtl/hdl/`.

```text
fa_types_pkg.vhd
memory.vhd
exp_rom.vhd
recip_rom.vhd
datapath_v2.vhd
controlpath_real.vhd
top_qkt_v2.vhd
encoder_types_pkg.vhd
linear_top.vhd
layer_norm_top.vhd
gelu_top.vhd
residual_top.vhd
encoder_top.vhd
encoder_stack_top.vhd
```

GHDL also requires `-frelaxed-rules` for the shared RAM variable in the existing `memory.vhd`. The encoder smoke test in `rtl/tb/tb_encoder_top.vhd` uses one row and one attention head by default. It checks LayerNorm, attention output, residuals and the final output with synthetic weights and periodic memory stalls. It passed in GHDL 4.1.0 with 64 final output words checked. Numerical comparison using real Whisper weights remains to be performed.

## Whisper encoder stack RTL

`rtl/hdl/encoder_stack_top.vhd` executes six encoder layers by default (`LAYERS_G=6`) using one instance of `encoder_top`. The FSM starts each layer after the previous layer completes. The result is the hidden-state matrix after the last encoder block, before the encoder's final normalization.

The memory interface adds `mem_layer`, a zero-based index used to select the parameter set for tensor IDs 12–26. Preload these parameters for all layers and preload the initial hidden states in `ID_X`. Activation and scratch tensors always use `mem_layer=0` and are reused between layers.

Two activation buffers alternate between input and output. The first layer reads `ID_X` and writes `ID_Y`. The second reads `ID_Y` and writes `ID_X`. This repeats for every layer without an additional matrix copy. When `all_done` goes high, `output_tensor` identifies the final buffer (`ID_X` for an even number of layers, `ID_Y` for an odd number). The other control and memory signals use the same protocol as `encoder_top`.

The stack smoke test in `rtl/tb/tb_encoder_stack_top.vhd` passed in GHDL 4.1.0 with two consecutive layers, one row, one attention head and different synthetic parameter sets. It checks parameter selection and the output of each layer. The full six-layer configuration has not been simulated.

The encoder UVM regression is described in [uvm/README.md](uvm/README.md). It uses the existing master/slave agent and sequencer classes with a memory-interface driver, monitors, an encoder reference model and grey-box checks of internal attention handshakes. Its three tests are configured in `uvm/scripts/encoder_tests.tsv` and launched with `uvm/scripts/run_encoder.tcl`. These UVM tests have not been compiled or run yet.

## Reproducing the UVM regression

The UVM regression uses **Vivado 2025.2 and XSim**. Start Vivado without an open project and run:

```tcl
source <repository-path>/uvm/scripts/run_fresh.tcl
```

The launcher creates a local project using the sources in `rtl/hdl/` and `uvm/`. It runs three `extended` cases from `uvm/scripts/tests.tsv`, covering randomized input with partial tiles, randomized input and output stalls, and reset during computation. The separate `numeric_range` case is a diagnostic test and runs outside this regression. See [the UVM README](uvm/README.md) for the testbench layout and result files.

A fresh Vivado/XSim run passed all three regression tests:

- `random_input_combined`: 3,584 outputs checked.
- `random_stalls_combined`: 3,072 outputs checked.
- `reset_compute`: reset checks passed.

Functional coverage databases were also generated and merged. Build and result directories are ignored by Git, so run the launcher to generate them locally.

## Other entry points

- `esl/final_app.py` runs the Whisper software and virtual platform integration. It uses PyTorch, Transformers, NumPy, audio libraries, and the project's compiled C++/SystemC components. Settings near the top of the file control audio input, attention layer replacement, comparisons, and matrix exports.
- The root `Makefile` provides targets for the ESL model (`make app`) and a GHDL test with real Whisper data (`make head`). These targets predate the folder reorganization and have not been revalidated in this checkout. Check their source paths and data-export settings before running them.
- `rtl/script/build_project.tcl` runs synthesis, implementation, report generation, and IP packaging in Vivado for the Zybo Z7-10.
- `driver/driver/Makefile` and `driver/app/test/Makefile` build the Linux kernel module and C test application on a configured target system. Both the driver and application have been tested on the board.

## Documentation

The detailed documents are in `docs/`:

- [Project and ESL documentation](docs/project_documentation.pdf): algorithm, SystemC/TLM platform, and design flow.
- [RTL documentation](docs/FA_RTL_dokumentacija.pdf): VHDL architecture and implementation.
- [UVM verification documentation](docs/Verifikacija_dokumentacija.pdf): verification environment and tests.
- [Driver documentation](docs/Drajveri_dokumentacija.pdf): Zynq software and Linux driver.

The [documentation index](docs/README.md) links to the same files.
