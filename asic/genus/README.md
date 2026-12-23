# Cadence Genus synthesis for SCL 180 nm

Genus converts synthesizable Verilog RTL into a gate-level netlist for a target ASIC process. It uses a Liberty library to select standard cells such as logic gates and flip-flops, then optimizes the mapped design against the clock and I/O timing constraints. In this project, the Verilog comes from our Vitis HLS export for the PYNQ-Z2 accelerator. The Liberty file determines which ASIC cells Genus can use and supplies their area, timing and power characteristics.

## Required inputs

| Input | Where to get it |
| --- | --- |
| [`run.tcl`](run.tcl) | This folder. It sets the clock and runs the Genus commands. |
| [Exported HLS IP ZIP](../../hls/exported_ip/xilinx_com_hls_transformer_axi_top_1_0.zip) | The repository. The script extracts the Verilog and memory initialization files automatically. |
| SCL 180 nm standard-cell Liberty file (`.lib`) | The default is the lab's FS120 6M1L slow-corner library shown below. Set `SCL180_LIB` to override it for a different workstation or corner. |
| Licensed Genus Common UI and `unzip` | Your Linux workstation. Both commands must be on your `PATH`. |

The simulation workload and trained weights are used later for functional verification and activity-based power analysis. This script works from the hardware description and the library.

## What the script does

| Stage | What happens |
| --- | --- |
| `read_hdl` and `elaborate` | Read the Verilog, select the top module and build its hardware hierarchy. |
| `check_design -unresolved` | Check for instantiated modules that are missing definitions. Audit mode stops after this stage. |
| Clock and I/O constraints | Set the target period on `ap_clk` and apply provisional I/O delays and clock uncertainty. A 20 ns period targets 50 MHz. |
| `syn_generic` | Convert RTL operations such as multiply, add and register updates into generic logic. |
| `syn_map` | Implement that logic using cells from the selected Liberty library. |
| `syn_opt` | Refine the mapped circuit against the timing constraints and optimization goals. |
| Report and write outputs | Save the mapped gate-level Verilog, timing constraints and synthesis reports. Physical placement and routing come later. |

## Run it

The default library path comes from the lab SoC flow. Use it on machines where that path is readable.

```text
/home/edcsd11/SCL_PDK/scl180/stdcell/fs120/6M1L/liberty/lib_flow_ss/tsl18fs120_scl_ss.lib
```

The EEG dot-product baseline uses a single standard-cell corner for synthesis. The SoC pad libraries and fast hold corner are outside the scope of this run. From the repository root, run the following in Bash.

```bash
cd asic/genus
set -o pipefail
MODE=dot PERIOD_NS=20 genus -files run.tcl 2>&1 | tee dot20.log
MODE=audit PERIOD_NS=20 genus -files run.tcl 2>&1 | tee audit.log
```

- **`dot`** maps the existing eight-lane fixed-point dot-product block. Use its reports to establish an arithmetic baseline for the chosen library and clock.
- **`audit`** elaborates the full `transformer_axi_top` hierarchy and checks its dependencies. The current export references six Xilinx floating-point IP modules. If elaboration stops before writing the report, inspect `audit.log`. Full accelerator synthesis requires compatible synthesizable replacements and a review of how its memories map to the target process.

## Read the results

The 50 MHz dot-product run writes to `results/dot-20/`. Runs at the same period reuse this folder, so save it before comparing libraries or corners.

| File | What to look for |
| --- | --- |
| `run_info.txt` | The Liberty file used for the run, the mode and the requested clock period for dot-product synthesis. The library identifies the corner used for reporting. |
| `unresolved.rpt` | Missing modules or black boxes. Check this before interpreting mapped results. |
| `constraints.rpt` | Timing constraint coverage. Check for unconstrained paths and confirm the timing units. |
| `area.rpt` | Total mapped standard-cell area for the synthesized block. A routed footprint also requires space for wiring, clock distribution, macros and power infrastructure as applicable. |
| `timing.rpt` | Critical paths and slack at the selected library corner. Negative slack means a reported path misses its timing requirement. |
| `power_vectorless.rpt` | Pre-layout power estimated with default switching activity. Representative inference activity and extracted interconnect parasitics improve the estimate later. |
| `mapped.v` and `mapped.sdc` | The gate-level netlist and timing constraints for subsequent verification and physical design. |
