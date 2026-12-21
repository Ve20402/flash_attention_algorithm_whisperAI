# FlashAttention UVM verification

This is the active UVM environment for the FlashAttention AXI4-Stream RTL. The package in `tb/fa_pkg.sv` includes the master and slave agents under `components/master/` and `components/slave/`. The environment also contains a reference model, scoreboard, functional coverage, a protocol checker, and reset checks.

## Run the regression

Use Vivado 2025.2 with XSim. In a new Vivado Tcl session with no open project, run:

```tcl
source <repository-path>/uvm/scripts/run_fresh.tcl
```

The script creates a local project in `uvm/build/` from `rtl/hdl/` and the UVM sources, then runs `uvm/scripts/run_all.tcl`. Results are written to `uvm/results/run_all_<timestamp>/`. Both directories are ignored by Git. To rerun with an already open project configured for `tb_fa_uvm`, source `uvm/scripts/run_all.tcl` directly.

`scripts/tests.tsv` defines the test configurations. The `extended` suite currently runs three tests:

- `random_input_combined`: eight heads, partial tiles, signed samples, and input gaps.
- `random_stalls_combined`: random input and output stalls, including a directed final-word stall.
- `reset_compute`: reset during computation, then checks that no stale output appears.

`numeric_range` is marked `diagnostic` and is not part of the regular three-test regression. See each run's `summary.txt`, `run_manifest.csv`, and per-test `status.csv` for results.

## Source layout

- `tb/`: interface, UVM package, test, and top-level testbench.
- `components/master/`: AXI input agent (Q/K/V stimulus and input monitor).
- `components/slave/`: AXI output agent (TREADY control and output monitor).
- `components/fa_*.svh`: environment, reference model, scoreboard, coverage, configuration, and protocol/reset checks.
- `scripts/`: regression launcher and test matrix.

The older standalone driver and monitor files are not part of `fa_pkg.sv`; the agent-based implementation is the active version.

## Encoder stack verification

The `encoder/` directory contains the UVM environment for `encoder_stack_top`. It uses the existing `m_agent`, `s_agent`, `m_sequencer` and `s_sequencer` classes from `components/`. The encoder package supplies the drivers, monitors, transactions and sequences for the memory request/acknowledge interface. The master driver controls reset and RUN. The slave driver implements external memory and returns data or acknowledges writes. Both monitors publish accepted transactions.

The stimulus prepares the initial hidden states and a parameter set for every layer. All layers share the activation buffers. The real-valued reference model calculates the full encoder stack independently using the initial input and weights. The scoreboard compares every layer output and attention output, checks tensor write counts and confirms the parameter bank and output buffer selection. The protocol checker verifies that stalled requests remain stable. It also observes internal encoder start/done signals and FlashAttention Q, KV and output acknowledgments to check the number of completed tiles per layer. Functional coverage records memory tensor IDs, parameter layers, stalls, partial tiles and compute reset.

The three configurations in `scripts/encoder_tests.tsv` exercise the following cases.

| Test | Rows | Heads | Layers | Checks |
| --- | ---: | ---: | ---: | --- |
| `directed` | 2 | 1 | 6 | Sequential execution, per-layer weights, output buffers and numerical results |
| `random_stalls` | 3 | 2 | 3 | Random signed data and weights, memory read/write stalls, multiple heads, partial tiles and odd layer count |
| `reset_compute` | 2 | 1 | 2 | Reset during attention in the second layer, quiescence, restart and complete output |

To run these tests in Vivado 2025.2 with XSim, open a Tcl console without an active project and use the following command.

```tcl
source <repository-path>/uvm/scripts/run_encoder.tcl
```

The launcher creates a simulation project and writes a status and functional coverage database for each test in `uvm/results/encoder_<timestamp>/`. This encoder UVM regression has not yet been compiled or run in Vivado.
