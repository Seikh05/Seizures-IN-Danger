# Full EEG Transformer synthesis

Use Genus Common UI on EDCSD07. In the Linux shell, update the checkout with `git pull --ff-only` on main, then launch Genus using your lab setup. In its Tcl console, use the absolute path of the updated checkout:

```tcl
cd /actual/path/to/Seizures-IN-Danger/asic/genus/full
source run_synthesis.tcl
```

The flow loads the FS120 slow standard-cell corner from /home/SCL_PDK/scl180. Set SCL180_LIB to override the path. constraints.sdc targets 50 MHz with provisional boundary loading. Genus writes reports and final exports to synth_out.

`rtl/` contains the 65 exported HLS Verilog files, four memory initialization files, and six ASIC operator implementations with a shared Verilog header. The script checks for all six definitions. Keep the header alongside the Verilog sources. The C model used by the tests is only a verification dependency.

## Floating-point operators

The existing HLS wrappers instantiate the following cores. Latency is measured at the inner IP ports in enabled clock edges. Each clocked core accepts one new operation per enabled edge and holds its pipeline state while `aclken` is low. Binary operations qualify the result using both input valid signals.

| Operation | Implementation | Latency |
| --- | --- | ---: |
| FP32 add | Magnitude alignment, signed addition/subtraction, normalization and rounding | 3 |
| FP32 multiply | 24-bit significand multiplication and rounding | 2 |
| FP32 divide | Restoring division with two quotient bits per arithmetic stage | 14 |
| FP32 square root | Digit-by-digit square root with two root bits per stage | 14 |
| FP32 exponential | Base-two range reduction, four lookup tables and fixed-point products | 8 |
| FP32 to FP64 | Combinational exponent rebias and fraction extension | 0 |

The cores use signed zero for subnormal inputs and underflow handling. Exponential is an approximation. Sampled valid outputs of the other five cores matched AMD's v7.1 C model bit for bit. Exponential's largest observed difference was one binary32 ULP (one representable step). The tests cover finite values, infinities, NaNs, cancellation, bubbles and clock-enable stalls. These are sampled results. See [test procedure](tests/README.md).

Two complete AXI simulations used the original model's weights and windows 0 and 7 from the HLS test vectors. Both matched the reference decisions. These examples come from held-out windows from training recordings. They check hardware integration; they do not estimate seizure detection performance on new patients.

The synthesis covers transformer_axi_top with its external AXI interface. Review RAM mapping and ROM initialization before interpreting area. This flow uses a single slow corner, with no pad ring or external DDR logic. Power is vectorless.
