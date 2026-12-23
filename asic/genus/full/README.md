# Full EEG Transformer synthesis

Use Genus Common UI on EDCSD07. Extract to a path without spaces. Launch Genus using your lab setup, then enter these commands in the Genus console.

```tcl
cd /actual/path/to/eeg_full_synthesis
source run_synthesis.tcl
```

The flow loads the FS120 slow standard-cell corner from /home/SCL_PDK/scl180. Set SCL180_LIB to override the path. constraints.sdc targets 50 MHz with provisional boundary loading. Genus writes reports and final exports to synth_out.

rtl/ contains the HLS export's 65 Verilog files and 4 initialization files. Six floating-point implementation modules are absent from the HLS export. The script checks for those definitions and stops until synthesizable implementations are supplied in rtl/. Do not use black-box stubs or Vivado simulation models for the ASIC baseline. Verify the replacements against reference vectors before mapping.

The synthesis covers transformer_axi_top with its external AXI interface. Review RAM mapping and ROM initialization before interpreting area. This flow uses a single slow corner, with no pad ring or external DDR logic. Power is vectorless.
