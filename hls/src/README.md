# EEG Transformer HLS IP — regenerated from the checkpoint

Rebuilds the accelerator IP from `best_transformer_optuna.pth`. Everything here was
verified against your own test set before being written down.

## What was established from your files

| Finding | Evidence |
|---|---|
| 602,369 parameters across 43 tensors | checkpoint, matches `weights.bin` size exactly |
| `weights.bin` layout recovered | every tensor located by byte search, no gaps, all row-major |
| `export_weights.py` reproduces it | **byte-identical** to your existing `weights.bin` |
| Encoder is **pre-norm** (`norm_first=True`) | only convention reproducing TN 109 / FP 1 / FN 0 / TP 74 |
| Activation is **GELU**, not ReLU | same sweep; ReLU gives 38 false negatives |
| Final LayerNorm sits **after** mean pooling | same sweep |
| Features are **log10**, then standardised per (channel, scale) | stats match `log10(train_X)` to 0.0e+00 |
| Scaler was fit on the **856 training windows** only, `ddof=0` | exact zero error on that split, not on the other two |
| Float kernel reproduces the reference | C simulation: RMS 5.3e-4, 0 decision flips |

The pre-norm result is worth noting: PyTorch's `nn.TransformerEncoderLayer` defaults to
post-norm, so this only works because the training script set `norm_first=True`. Your
existing `weights.bin` is also *stored* in pre-norm order, which agrees.

## Files

| File | Purpose |
|---|---|
| `export_weights.py` | checkpoint → `weights.bin`, `weights_fixed.bin`, `weights_layout.h` |
| `read_pth.py` | numpy-only checkpoint reader, used when torch is not installed |
| `weights_layout.h` | generated offset table, included by the kernel |
| `transformer.h` | dimensions and number types |
| `transformer_axi_top.cpp` | the kernel |
| `transformer_tb.cpp` | C simulation against the golden logits |
| `run_hls.tcl` | build, simulate, synthesise, export IP |
| `test_input.dat` | 184 × 736 preprocessed test windows |
| `golden_logits.dat` | 184 reference logits from the numpy forward pass |
| `test_labels.dat` | 184 labels |
| `ap_fixed_sim.h` | host stand-in for `ap_fixed.h`, for width sweeps with g++ |

## Quick start

```cmd
python export_weights.py best_transformer_optuna.pth . --verify weights.bin
vitis_hls -f run_hls.tcl -tclargs z2 float
vitis_hls -f run_hls.tcl -tclargs z2 fixed
```

C simulation must print `PASS` before synthesis is worth looking at.

## Number formats

Measured over all 184 windows: peak |weight| 1.0394, peak |activation| 10.4224.
The decision boundary sits at logit 3.2598 and the closest window is 0.3102 away,
so the worst-case logit error must stay well under 0.31.

| Configuration | logit RMS | worst | margin to 0.31 |
|---|---|---|---|
| `w<16,2> a<16,6> acc<32,12>` RND/SAT | 2.6e-3 | 2.6e-2 | 12× — **use this** |
| same with TRN/WRAP (ap_fixed defaults) | 4.8e-3 | 3.7e-2 | 8× |
| `w<16,6>` (6 integer bits on weights) | 1.9e-2 | 1.8e-1 | 1.7× — wasteful |
| `w<12,2>` | 1.9e-2 | 1.8e-1 | 1.7× |
| `acc<24,12>` | 4.0e-3 | 3.4e-2 | 9× — fine |
| `acc<20,12>` | 6.6e-2 | 4.4e-1 | **over margin** |
| `a<12,6>` | 4.8e-2 | 5.2e-1 | **over margin** |
| `w<8,2>` | 1.7e-1 | 1.7e0 | **over margin** |

Weights peak at 1.04, so six integer bits throws away four bits of resolution for
nothing: `ap_fixed<16,2>` is the right choice and costs no area. The last three rows
still reproduce the confusion matrix on these 184 windows, but their worst-case error
exceeds the distance to the boundary — they pass by luck, not by design. Do not report
them as safe.

## Sizing

`MAC_UNROLL` in `transformer.h` is the area dial. At 8, the inner loops issue eight
multiply-accumulates per cycle, giving roughly 1.8 M cycles per window, about 18 ms at
100 MHz against a 2 s window stride. Raise it to 16 to halve latency and roughly double
DSP use; lower it to 4 if placement fails.

Each weight row is read from DDR once and reused across all 23 tokens, so DDR traffic
per inference is exactly the blob size — 2.4 MB as float, 1.2 MB as int16.
