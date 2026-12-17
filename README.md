# Seizures-IN-Danger

## FPGA-Accelerated Transformer Architecture for Real-Time Epileptic Seizure Detection from EEG

PMEC, Dept. of ETC, Group 2(A) - supervisor Dr. Raghunandan Swain

Board-independent FPGA deployment of a Transformer seizure detector (CHB-MIT, 23-channel EEG).

| Board | Status |
|---|---|
| PYNQ-Z2 (Zynq-7020, xc7z020clg400-1) | Implemented and measured: everything in this repository |
| ZedBoard (Zynq-7000) | Planned, for a direct comparison with related work |
| Other Zynq-7000 boards | Planned |

Current implementation on the PYNQ-Z2:
Morlet-wavelet features on the ARM core, Transformer in the FPGA (Vitis HLS IP, 16-bit fixed point, 100 MHz).

## Contents

| Folder | What is in it |
|---|---|
| `hls/src/` | HLS C++ source (`transformer_axi_top_z2.cpp`, headers), testbench, test vectors, `weights.bin`, weight export script |
| `hls/vitis_project/` | Vitis HLS config (`hls_config.cfg`: top `transformer_axi_top`, `-DUSE_FIXED`, 10 ns clock) |
| `hls/reports/` | Synthesis reports, C-simulation log (PASS, 0 decision flips on 184 windows) |
| `hls/exported_ip/` | Packaged IP (`xilinx_com_hls_transformer_axi_top_1_0.zip`) used in Vivado |
| `vivado_block_design/` | Block design picture, `design_1.bd`, `design_1_bd.tcl` (re-creates the design), HDL wrapper |
| `circuit_diagram/` | BioAmp EXG Pill -> ADS1115 -> PYNQ-Z2 wiring |
| `reports/` | `resource_utilization_report.pdf`: utilization (whole design and per block), timing, power estimate, measured performance, HLS vs implementation, comparison with related work |
| `pynq_z2/realtime/` | Board code: `rt_lib.py`, `rt_live.py`, notebooks A (replay), B (live sensor), C (multi-recording replay), D (live real-time chain), bitstream + hwh, weights, normalisation, wavelet filters |
| `pynq_z2/realtime_retrained_model/` | Retrained model for the same bitstream: weights, normalisation, threshold, replay (A2) and live display (E) notebooks |
| `pynq_z2/board_test_184_windows/` | Board test notebook and the 184 test windows |
| `pynq_z2/results/` | Executed notebooks, plots and CSVs for A, B, C (partial, 2 of 9) and D |

## Running on the board (PYNQ image v3.1.1)
Copy `pynq_z2/realtime/` to `/home/xilinx/jupyter_notebooks/realtime/` and open the notebooks in Jupyter
(`http://192.168.2.99:9090`). Register map: CTRL 0x00, weights 0x10, feat_in 0x18, logit_out 0x20.
Addresses: transformer 0x4000_0000, AXI IIC 0x4080_0000; I2C on Arduino SCL P15 / SDA P16; ADS1115 at 0x48.

## Key results (board)

| Test | Result |
|---|---|
| Resources (post-route, whole design) | 13,118 LUT (24.66 %), 11,238 FF (10.56 %), 29.5 BRAM36 (21.07 %), 50 DSP (22.73 %); WNS +1.130 ns at 100 MHz |
| 184 held-out windows | TN 109, FP 1, FN 0, TP 74; 0 decision flips vs the float model |
| FPGA latency | 26.99 ms per 4 s window (measured) |
| Replay chb01_03 (full hour) | TP 14, FN 7, FP 8, TN 1,770; last sample -> decision 502.6 ms mean (2 s budget) |
| Live chain, 4 x 60 s (116 decisions) | 465-505 ms mean, 649 ms worst; FPGA 27.0-27.3 ms; always kept up |
| Board vs bit-accurate PC model | chb01_03, chb01_15: 0 different decisions |
| Retrained model on the board, 9 seizure recordings | 9/9 seizures, 0 false alarms (3 in a row); 0 different decisions vs the bit-accurate PC model in 16,191 windows |
| Retrained model, fixed point, 60.6 h continuous test EEG | 3/3 seizures, 0.18 false alarms per hour (3 in a row), specificity 99.88 % |

Notes: the 184 windows are held-out windows, not held-out patients. In the live tests one channel is copied to all 23
model inputs, so they measure timing, not seizure classification. Power is a Vivado estimate (1.661 W), not measured.

The retrained model's continuous-EEG result comes from the bit-accurate fixed-point model over all 83 validation and
test recordings (121.6 h); see `pynq_z2/results/E_fixed_point_121h_retrained_model/`. Validation 6/6 seizures,
0.02 false alarms per hour. Same 9 patients as training (split by recording): not patient-independent.
