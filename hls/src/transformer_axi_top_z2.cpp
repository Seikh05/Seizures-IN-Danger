// EEG Transformer seizure-detection accelerator - PYNQ-Z2 (xc7z020) version.
//
// Same model, same weights.bin and same three-pointer interface as
// transformer_axi_top.cpp. Only the arithmetic and the structure changed:
//
//  1. Multiplies use the real 16x16-bit operands (one DSP each).
//  2. Dot products accumulate at full precision and round/saturate ONCE, when
//     the result is stored. The original rounded and saturated after every
//     addition, which chained too much logic into one clock cycle.
//  3. One shared matrix engine (lin_in -> lin_out) does every linear layer,
//     instead of five separate copies.
//  4. LayerNorm, softmax and pooling sums are fixed point, not float.
//  5. GELU is an exact lookup table (gelu_table.h) instead of a float tanh.
//
// Build with -DUSE_FIXED for both the kernel and the testbench.

#include "transformer.h"
#include "weights_layout.h"
#include "gelu_table.h"
#include <hls_math.h>

#ifndef USE_FIXED
#error "transformer_axi_top_z2.cpp is fixed point only: add -DUSE_FIXED to syn.cflags and tb.cflags"
#endif

static_assert(ACT_W - ACT_I == GELU_FRAC, "gelu_table.h was generated for a different act_t");
static_assert(DFF % MAC_UNROLL == 0 && HDIM % MAC_UNROLL == 0 && FEAT % MAC_UNROLL == 0,
              "MAC_UNROLL must divide 32, 64 and 512");

static_assert(WL_NORM1_BIAS == WL_NORM1_WEIGHT + DMODEL && WL_NORM2_BIAS == WL_NORM2_WEIGHT + DMODEL
              && W_NORM_BIAS == W_NORM_WEIGHT + DMODEL, "LayerNorm weight and bias must be adjacent");

static const int PAR  = MAC_UNROLL;   // parallel multiply-accumulate lanes
static const int MAXW = DFF;          // widest vector any layer needs (512)

// Exact accumulators: wide enough that no sum can overflow, so no saturation
// logic is needed inside the loops.
typedef ap_fixed<42, 18> macc_t;      // sum of 512 (act x weight) products + bias
typedef ap_fixed<40, 20> dot_t;       // sum of 64 or 128 (act x act) products
typedef ap_ufixed<24, 1> prob_t;      // exp() results, 0..1
typedef ap_ufixed<18, 1> att_t;       // normalised attention weights, 0..1

// ---------------------------------------------------------------------------
// Burst n weights from DDR and convert float -> wt_t. Inlined on purpose: as a
// separate function HLS cannot prove dst and g are different memories, and it
// then reads DDR one word at a time instead of in bursts.
// ---------------------------------------------------------------------------
template <int N>
static void load_weights(const mem_t *g, int off, int n, wt_t (&dst)[N])
{
#pragma HLS INLINE
LOAD_W:
    for (int i = 0; i < n; i++) {
#pragma HLS PIPELINE II=1
#pragma HLS LOOP_TRIPCOUNT min=1 max=512 avg=170
        dst[i] = (wt_t)g[off + i];
    }
}

// ---------------------------------------------------------------------------
// Sum of PAR products. Kept as its own pipelined function so HLS cannot merge
// the caller's running total into this adder chain. When it did, the total had
// to pass through the whole chain in one clock cycle (about 12 ns).
// ---------------------------------------------------------------------------
template <class SUM, class A, class B>
static SUM dot_par(const A a[PAR], const B b[PAR])
{
#pragma HLS INLINE off
#pragma HLS PIPELINE II=1
#pragma HLS ARRAY_PARTITION variable=a complete
#pragma HLS ARRAY_PARTITION variable=b complete
    SUM s = 0;
    for (int k = 0; k < PAR; k++) {
#pragma HLS UNROLL
        s += a[k] * b[k];
    }
    return s;
}

// ---------------------------------------------------------------------------
// y[t][o] = bias[o] + sum_i x[t][i] * W[o][i]      for t < ntok
// Each weight row is read once and reused for every token.
// ---------------------------------------------------------------------------
static void linear_tokens(const mem_t *g, int w_off, int b_off,
                          int n_in, int n_out, int ntok,
                          const act_t x[NTOK][MAXW], act_t y[NTOK][MAXW])
{
#pragma HLS INLINE off
    wt_t wrow[MAXW], bias[MAXW];
#pragma HLS ARRAY_PARTITION variable=wrow cyclic factor=PAR
#pragma HLS ARRAY_PARTITION variable=bias cyclic factor=PAR

    const int nblk  = n_in / PAR;
    const int total = ntok * nblk;
    int row = w_off;

    load_weights(g, b_off, n_out, bias);

LIN_OUT:
    for (int o = 0; o < n_out; o++) {
#pragma HLS LOOP_TRIPCOUNT min=1 max=512 avg=256
        load_weights(g, row, n_in, wrow);
        row += n_in;

        const macc_t b = bias[o];
        macc_t acc = 0;
        int t = 0, m = 0;
    LIN_MAC:
        for (int n = 0; n < total; n++) {
#pragma HLS PIPELINE II=1
#pragma HLS LOOP_TRIPCOUNT min=16 max=1472 avg=480
            act_t a[PAR];
            wt_t  w[PAR];
#pragma HLS ARRAY_PARTITION variable=a complete
#pragma HLS ARRAY_PARTITION variable=w complete
            for (int k = 0; k < PAR; k++) {
#pragma HLS UNROLL
                a[k] = x[t][m * PAR + k];
                w[k] = wrow[m * PAR + k];
            }
            const macc_t part = dot_par<macc_t, act_t, wt_t>(a, w);
            acc = (m == 0 ? b : acc) + part;
            if (m == nblk - 1) {
                y[t][o] = (act_t)acc;      // the only rounding in the layer
                m = 0;
                t++;
            } else {
                m++;
            }
        }
    }
}

// ---------------------------------------------------------------------------
// LayerNorm over the DMODEL features of each token (biased variance, as
// torch.nn.LayerNorm). Sums are exact; only 1/sqrt is done in float, once
// per token.
// ---------------------------------------------------------------------------
static void layernorm_tokens(const mem_t *g, int w_off, int ntok,
                             const act_t x[NTOK][DMODEL], act_t y[NTOK][MAXW])
{
#pragma HLS INLINE off
    // weight (gamma) and bias (beta) are adjacent in weights.bin: one burst
    wt_t gb[2 * DMODEL];
    load_weights(g, w_off, 2 * DMODEL, gb);

LN_TOKEN:
    for (int t = 0; t < ntok; t++) {
#pragma HLS LOOP_TRIPCOUNT min=1 max=23 avg=23
        ap_fixed<24, 14> sum = 0;
        dot_t sq = 0;
    LN_STATS:
        for (int d = 0; d < DMODEL; d++) {
#pragma HLS PIPELINE II=1
            const act_t v = x[t][d];
            sum += v;
            sq  += v * v;
        }
        // mean = sum / 128: same bits, binary point moved 7 places
        ap_fixed<24, 7> mu;
        mu.range(23, 0) = sum.range(23, 0);
        // variance * 128^2 = 128 * sum(x^2) - sum(x)^2, exact
        const ap_fixed<50, 30> sq128  = (ap_fixed<50, 30>)sq * 128;
        const ap_fixed<50, 30> sumsq  = sum * sum;
        const ap_fixed<50, 30> var128 = sq128 - sumsq;
        const float var  = (float)var128 * (1.0f / (float)(DMODEL * DMODEL));
        const float invf = 1.0f / sqrtf(var + LN_EPS);   // at most 316
        const ap_ufixed<25, 9> inv = invf;

    LN_APPLY:
        for (int d = 0; d < DMODEL; d++) {
#pragma HLS PIPELINE II=1
            const ap_fixed<25, 8> c = x[t][d] - mu;
            const ap_fixed<24, 6> n = c * inv;           // |n| <= sqrt(127)
            y[t][d] = (act_t)(n * gb[d] + gb[DMODEL + d]);
        }
    }
}

// ---------------------------------------------------------------------------
// Attention. qkv holds [Q | K | V], 128 values each; ctx receives the result.
// ---------------------------------------------------------------------------
static void attention(const act_t qkv[NTOK][MAXW], act_t ctx[NTOK][MAXW])
{
#pragma HLS INLINE off
ATT_HEAD:
    for (int h = 0; h < NHEAD; h++) {
    ATT_QUERY:
        for (int i = 0; i < NTOK; i++) {
            dot_t  score[NTOK];
            prob_t e[NTOK];
            att_t  att[NTOK];
            dot_t  maxs = 0, acc = 0;

        ATT_SCORE:
            for (int j = 0; j < NTOK; j++) {
            ATT_DOT:
                for (int m = 0; m < HDIM / PAR; m++) {
#pragma HLS PIPELINE II=1
                    act_t q[PAR], v[PAR];
#pragma HLS ARRAY_PARTITION variable=q complete
#pragma HLS ARRAY_PARTITION variable=v complete
                    for (int k = 0; k < PAR; k++) {
#pragma HLS UNROLL
                        q[k] = qkv[i][h * HDIM + m * PAR + k];
                        v[k] = qkv[j][DMODEL + h * HDIM + m * PAR + k];
                    }
                    const dot_t part = dot_par<dot_t, act_t, act_t>(q, v);
                    acc = (m == 0 ? (dot_t)0 : acc) + part;
                    if (m == HDIM / PAR - 1) {
                        score[j] = acc;
                        if (j == 0 || acc > maxs) maxs = acc;
                    }
                }
            }

            ap_ufixed<30, 6> denom = 0;                  // 1 .. 23
        ATT_EXP:
            for (int j = 0; j < NTOK; j++) {
#pragma HLS PIPELINE II=1
                const ap_fixed<41, 21> diff = score[j] - maxs;   // <= 0
                const prob_t p = expf((float)diff * ATT_SCALE);
                e[j] = p;
                denom += p;
            }
            const prob_t rdenom = 1.0f / (float)denom;

        ATT_NORM:
            for (int j = 0; j < NTOK; j++) {
#pragma HLS PIPELINE II=1
                att[j] = e[j] * rdenom;
            }

            macc_t lane[PAR];
#pragma HLS ARRAY_PARTITION variable=lane complete
        ATT_MIX:
            for (int m = 0; m < HDIM / PAR; m++) {
            ATT_WSUM:
                for (int j = 0; j < NTOK; j++) {
#pragma HLS PIPELINE II=1
                    for (int k = 0; k < PAR; k++) {
#pragma HLS UNROLL
                        const macc_t p = att[j] * qkv[j][2 * DMODEL + h * HDIM + m * PAR + k];
                        const macc_t s = (j == 0 ? (macc_t)0 : lane[k]) + p;
                        lane[k] = s;
                        if (j == NTOK - 1) ctx[i][h * HDIM + m * PAR + k] = (act_t)s;
                    }
                }
            }
        }
    }
}

// GELU(v) = max(v, 0) - T(|v|). T is zero at act_t resolution beyond the table.
static void gelu_tokens(const act_t x[NTOK][MAXW], act_t y[NTOK][MAXW])
{
#pragma HLS INLINE off
GELU_T:
    for (int t = 0; t < NTOK; t++)
    GELU_D:
        for (int d = 0; d < DFF; d++) {
#pragma HLS PIPELINE II=1
            const act_t v = x[t][d];
            ap_int<ACT_W> raw;
            raw.range(ACT_W - 1, 0) = v.range(ACT_W - 1, 0);
            const int r   = raw.to_int();
            const int mag = r < 0 ? -r : r;
            const int corr = mag < GELU_SIZE ? (int)GELU_TABLE[mag & (GELU_SIZE - 1)] : 0;
            const ap_int<ACT_W> res = (r < 0 ? 0 : r) - corr;
            act_t out;
            out.range(ACT_W - 1, 0) = res.range(ACT_W - 1, 0);
            y[t][d] = out;
        }
}

// h = h + y
static void residual_add(act_t h[NTOK][DMODEL], const act_t y[NTOK][MAXW])
{
#pragma HLS INLINE off
RES_T:
    for (int t = 0; t < NTOK; t++)
    RES_D:
        for (int d = 0; d < DMODEL; d++) {
#pragma HLS PIPELINE II=1
            h[t][d] = (act_t)(h[t][d] + y[t][d]);
        }
}

// ---------------------------------------------------------------------------
// Top level.
//
// feat_in  : NTOK * FEAT floats, already log10-ed and standardised by the host
// logit_out: one float, the raw logit; host applies sigmoid and the threshold
// ---------------------------------------------------------------------------
extern "C" void transformer_axi_top(const mem_t *weights,
                                    const mem_t *feat_in,
                                    mem_t *logit_out)
{
#pragma HLS INTERFACE m_axi port=weights   offset=slave bundle=gmem depth=602369 latency=32
#pragma HLS INTERFACE m_axi port=feat_in   offset=slave bundle=gmem depth=736 latency=32
#pragma HLS INTERFACE m_axi port=logit_out offset=slave bundle=gmem depth=1 latency=32
#pragma HLS INTERFACE s_axilite port=weights   bundle=control
#pragma HLS INTERFACE s_axilite port=feat_in   bundle=control
#pragma HLS INTERFACE s_axilite port=logit_out bundle=control
#pragma HLS INTERFACE s_axilite port=return    bundle=control
#pragma HLS ALLOCATION function instances=linear_tokens limit=1
#pragma HLS ALLOCATION function instances=layernorm_tokens limit=1
#pragma HLS ALLOCATION function instances=residual_add limit=1

    static act_t lin_in[NTOK][MAXW];      // matrix engine input
#pragma HLS ARRAY_PARTITION variable=lin_in cyclic factor=PAR dim=2
    static act_t lin_out[NTOK][MAXW];     // matrix engine output
#pragma HLS ARRAY_PARTITION variable=lin_out cyclic factor=PAR dim=2
    static act_t h[NTOK][DMODEL];         // the residual stream

LOAD_FEAT:
    for (int t = 0; t < NTOK; t++)
        for (int f = 0; f < FEAT; f++) {
#pragma HLS PIPELINE II=1
            lin_in[t][f] = (act_t)feat_in[t * FEAT + f];
        }

    // linear projection 32 -> 128, then the learned positional embedding
    linear_tokens(weights, W_INPUT_PROJ_WEIGHT, W_INPUT_PROJ_BIAS,
                  FEAT, DMODEL, NTOK, lin_in, lin_out);
ADD_POS:
    for (int t = 0; t < NTOK; t++)
        for (int d = 0; d < DMODEL; d++) {
#pragma HLS PIPELINE II=1
            const wt_t pos = (wt_t)weights[W_POSITION + t * DMODEL + d];
            h[t][d] = (act_t)(lin_out[t][d] + pos);
        }

LAYERS:
    for (int l = 0; l < NLAYER; l++) {
        const int base = W_LAYER0_BASE + l * W_LAYER_STRIDE;

        // x = x + attn(norm1(x))
        layernorm_tokens(weights, base + WL_NORM1_WEIGHT, NTOK, h, lin_in);
        linear_tokens(weights, base + WL_ATTN_IN_PROJ_WEIGHT, base + WL_ATTN_IN_PROJ_BIAS,
                      DMODEL, 3 * DMODEL, NTOK, lin_in, lin_out);
        attention(lin_out, lin_in);
        linear_tokens(weights, base + WL_ATTN_OUT_PROJ_WEIGHT, base + WL_ATTN_OUT_PROJ_BIAS,
                      DMODEL, DMODEL, NTOK, lin_in, lin_out);
        residual_add(h, lin_out);

        // x = x + ff(norm2(x))
        layernorm_tokens(weights, base + WL_NORM2_WEIGHT, NTOK, h, lin_in);
        linear_tokens(weights, base + WL_LINEAR1_WEIGHT, base + WL_LINEAR1_BIAS,
                      DMODEL, DFF, NTOK, lin_in, lin_out);
        gelu_tokens(lin_out, lin_in);
        linear_tokens(weights, base + WL_LINEAR2_WEIGHT, base + WL_LINEAR2_BIAS,
                      DFF, DMODEL, NTOK, lin_in, lin_out);
        residual_add(h, lin_out);
    }

    // mean pool over tokens; the result goes back into row 0 of h
    act_t pooled[DMODEL];
    const ap_ufixed<20, -4> inv_ntok = 1.0 / NTOK;
    ap_fixed<22, 12> psum = 0;
POOL:
    for (int d = 0; d < DMODEL; d++)
        for (int t = 0; t < NTOK; t++) {
#pragma HLS PIPELINE II=1
            psum = (t == 0 ? (ap_fixed<22, 12>)0 : psum) + h[t][d];
            if (t == NTOK - 1) pooled[d] = (act_t)(psum * inv_ntok);
        }
POOL_COPY:
    for (int d = 0; d < DMODEL; d++) {
#pragma HLS PIPELINE II=1
        h[0][d] = pooled[d];
    }

    // final LayerNorm (after pooling), then the 128 -> 1 classifier
    layernorm_tokens(weights, W_NORM_WEIGHT, 1, h, lin_in);
    linear_tokens(weights, W_CLASSIFIER_WEIGHT, W_CLASSIFIER_BIAS,
                  DMODEL, 1, 1, lin_in, lin_out);

    logit_out[0] = (mem_t)lin_out[0][0];
}
