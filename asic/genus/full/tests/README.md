# Floating-point RTL verification

Run in a fresh directory with Python 3 and Vivado Simulator on PATH. In Bash, set `FULL` to the absolute path of the repository's `asic/genus/full` directory. Set `FPO_MODEL` to the installed AMD Floating-Point v7.1 bit-accurate C model shared library for your operating system. On Linux, make its dependent libraries available through the library search path.

```bash
set -euo pipefail
RTL="$FULL/rtl"
TESTS="$FULL/tests"
cd "$(mktemp -d)"
python3 "$TESTS/check_fp.py"
xvlog -i "$RTL" "$RTL"/*.v
xvlog -sv "$TESTS/fp_cores_tb.sv" "$TESTS/transformer_smoke_tb.sv"
xelab fp_cores_tb -s fp_test
xsim fp_test -runall
python3 "$TESTS/check_fp.py" --model "$FPO_MODEL"

cp "$RTL"/*.dat .
python3 "$TESTS/check_windows.py"
xelab transformer_smoke_tb -s transformer_test
xsim transformer_test -runall
python3 "$TESTS/check_windows.py" --check
```

The seeded operator test supplies 17,056 cycles. Each operation has a separate expected-result queue with its enabled-edge latency. The checker verifies valid timing and the output bits whenever valid is asserted, including during stalls.

| Core | Valid output samples checked | Largest observed difference from AMD C model (ULP) |
| --- | ---: | ---: |
| Add | 13,459 | 0 |
| Multiply | 13,416 | 0 |
| Divide | 13,442 | 0 |
| Square root | 15,103 | 0 |
| Exponential | 15,124 | 1 |
| Widen | 15,100 | 0 |

Full-module simulation uses the original HLS model weights and two 23 x 32 input tensors. The bench writes the AXI-Lite control registers, serves AXI reads, and captures the output from the accelerator's AXI write. The acceptance bound is 0.021 against the float logits, with agreement at the original model's decision threshold.

| Window index | RTL logit | Repository float reference | Decision |
| --- | ---: | ---: | --- |
| 0 | -6.91601562 | -6.91650449 | Below threshold |
| 7 | 5.97753906 | 5.97757061 | Above threshold |

XSim 2025.2 produced these results. The following optional Yosys checks can be run from `rtl/`. The first maps the six new cores to generic logic. The second elaborates and checks the complete parameterized design. Use Genus with your lab's SCL library for technology mapping, area and timing.

```bash
yosys -p 'read_verilog *_ip.v; hierarchy -check; proc; opt; memory; opt; techmap; opt; check -assert; stat'
yosys -p 'read_verilog -defer *.v; hierarchy -check -top transformer_axi_top; proc; opt_clean; check -assert; stat'
```
