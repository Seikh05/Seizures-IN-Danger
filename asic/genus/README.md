# Cadence Genus on Linux

Use a licensed Genus Common UI installation and unzip. From the repository root run

```bash
cd asic/genus
export LIB=/absolute/path/to/standard_cells.lib
test -r "$LIB" && echo "Library readable"
set -o pipefail
MODE=dot PERIOD_NS=20 genus -files run.tcl 2>&1 | tee dot20.log
MODE=audit PERIOD_NS=20 genus -files run.tcl 2>&1 | tee audit.log
```

Replace LIB with your approved Liberty file, e.g. sg13g2_stdcell_typ_1p20V_25C.lib for IHP. Keep PDK files outside Git.
The script extracts the existing HLS ZIP automatically. Use separate worktrees for different libraries, since runs reuse results/<mode>-<period>.

- dot maps one eight-lane dot product. Check unresolved.rpt and constraints.rpt before using area.rpt, timing.rpt or power_vectorless.rpt.
- audit elaborates the full accelerator. Missing Xilinx floating-point IP can halt elaboration before the report. Inspect audit.log. Replace those dependencies and review memory mapping before attempting full synthesis.

These are exploratory constraints. Check clock units (20 ns means 50 MHz), input drive and output loads. Power is a pre-layout estimate with default activity. No full-chip area or tape-out feasibility is established.
