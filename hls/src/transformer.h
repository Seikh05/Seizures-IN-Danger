// Shared dimensions and number types for the EEG Transformer accelerator.
//
// Architecture is the verified one from best_params.json:
//   23 tokens (EEG channels), 32 scalogram values per token,
//   linear projection 32 -> 128, learned positional embedding,
//   3 pre-norm encoder layers, 2 heads, feed-forward 512, GELU,
//   mean pool over tokens -> LayerNorm -> Linear 128 -> 1 logit.
#ifndef TRANSFORMER_H
#define TRANSFORMER_H

#define NTOK    23          // EEG channels used as tokens
#define FEAT    32          // scalogram scales per channel
#define DMODEL  128
#define NHEAD   2
#define HDIM    (DMODEL / NHEAD)   // 64
#define DFF     512
#define NLAYER  3

#define LN_EPS      1.0e-5f
#define ATT_SCALE   0.125f  // 1 / sqrt(HDIM) = 1/8, exact

// Decision threshold tuned on validation. The host normally applies this;
// it is here so the testbench can score without hard-coding it twice.
#define DECISION_THRESHOLD 0.9630248546600342f

// ---------------------------------------------------------------------------
// Number types.
//
// Measured over all 184 test windows:
//   peak |weight|      = 1.0394   -> 2 integer bits is enough
//   peak |activation|  = 10.4224  -> 5 integer bits, 6 for headroom
//   a 128-term dot product can grow ~7 bits -> accumulator carries 12
//
// Build with -DUSE_FIXED to switch the datapath to fixed point. Start in
// float, confirm the logits match the golden reference, then switch.
// ---------------------------------------------------------------------------
// Widths are macros so a sweep can override them from the command line.
#ifndef WT_W
#define WT_W  16
#define WT_I   2
#endif
#ifndef ACT_W
#define ACT_W 16
#define ACT_I  6
#endif
#ifndef ACC_W
#define ACC_W 32
#define ACC_I 12
#endif

#ifdef USE_FIXED
#include <ap_fixed.h>
// Rounding and saturation are named explicitly. ap_fixed defaults to AP_TRN
// (truncate toward minus infinity) and AP_WRAP (silent overflow), which costs
// accuracy here for no area saving worth having.
#ifndef FX_Q
#define FX_Q AP_RND_CONV
#define FX_O AP_SAT
#endif
typedef ap_fixed<WT_W,  WT_I,  FX_Q, FX_O> wt_t;    // weights and biases
typedef ap_fixed<ACT_W, ACT_I, FX_Q, FX_O> act_t;   // activations
typedef ap_fixed<ACC_W, ACC_I, FX_Q, FX_O> acc_t;   // dot-product accumulators
#else
typedef float wt_t;
typedef float act_t;
typedef float acc_t;
#endif

// DDR word type. weights.bin and the feature buffer are both float32, so the
// kernel converts on load and the host never has to know the internal widths.
typedef float mem_t;

// Unroll factor on the inner multiply-accumulate loops. This is the main
// area/latency dial: 8 fits xc7z020 comfortably, 16 roughly doubles DSP use.
#ifndef MAC_UNROLL
#define MAC_UNROLL 8
#endif

extern "C" void transformer_axi_top(const mem_t *weights,
                                    const mem_t *feat_in,
                                    mem_t *logit_out);

#endif // TRANSFORMER_H
