// C simulation testbench. Runs all 184 test windows through the kernel and
// compares against the numpy golden reference taken from the same checkpoint.
//
// Fixtures expected in the working directory (set by run_hls.tcl):
//   weights.bin        float32, 602369 values
//   test_input.dat     184 rows of 736 log10-standardised floats
//   golden_logits.dat  184 reference logits
//   test_labels.dat    184 labels, 0 or 1
//
// Exit status 0 means the comparison passed.

#include "transformer.h"
#include "weights_layout.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <vector>

#define NWIN 184

static bool read_floats(const char *path, std::vector<float> &out, size_t expect)
{
    FILE *f = fopen(path, "rb");
    if (!f) { printf("cannot open %s\n", path); return false; }
    out.resize(expect);
    size_t got = fread(out.data(), sizeof(float), expect, f);
    fclose(f);
    if (got != expect) { printf("%s: read %zu of %zu floats\n", path, got, expect); return false; }
    return true;
}

static bool read_text(const char *path, std::vector<float> &out, size_t expect)
{
    FILE *f = fopen(path, "r");
    if (!f) { printf("cannot open %s\n", path); return false; }
    out.clear();
    double v;
    while (fscanf(f, "%lf", &v) == 1) out.push_back((float)v);
    fclose(f);
    if (out.size() != expect) { printf("%s: got %zu values, expected %zu\n", path, out.size(), expect); return false; }
    return true;
}

int main()
{
    std::vector<float> w, x, golden, labels;
    if (!read_floats("weights.bin", w, W_TOTAL_WORDS)) return 1;
    if (!read_text("test_input.dat", x, (size_t)NWIN * NTOK * FEAT)) return 1;
    if (!read_text("golden_logits.dat", golden, NWIN)) return 1;
    if (!read_text("test_labels.dat", labels, NWIN)) return 1;

    printf("weights  : %d values, max |w| = ", W_TOTAL_WORDS);
    float wmax = 0.0f;
    for (int i = 0; i < W_TOTAL_WORDS; i++) if (fabsf(w[i]) > wmax) wmax = fabsf(w[i]);
    printf("%.6f\n", wmax);
#ifdef USE_FIXED
    printf("datapath : FIXED point\n");
#else
    printf("datapath : float\n");
#endif
    printf("windows  : %d\n\n", NWIN);

    double sse = 0.0, worst = 0.0;
    int worst_i = -1, flips = 0;
    int cm[2][2] = {{0, 0}, {0, 0}};
    int cm_ref[2][2] = {{0, 0}, {0, 0}};

    for (int n = 0; n < NWIN; n++) {
        float logit = 0.0f;
        transformer_axi_top(w.data(), &x[(size_t)n * NTOK * FEAT], &logit);

        const double d = (double)logit - (double)golden[n];
        sse += d * d;
        if (fabs(d) > worst) { worst = fabs(d); worst_i = n; }

        const int t = (int)labels[n];
        const int p     = (1.0f / (1.0f + expf(-logit)))     >= DECISION_THRESHOLD ? 1 : 0;
        const int p_ref = (1.0f / (1.0f + expf(-golden[n]))) >= DECISION_THRESHOLD ? 1 : 0;
        cm[t][p]++;
        cm_ref[t][p_ref]++;
        if (p != p_ref) {
            flips++;
            printf("  window %3d flips: logit %+.4f vs golden %+.4f\n", n, logit, golden[n]);
        }
    }

    printf("\nlogit RMS error vs golden : %.3e\n", sqrt(sse / NWIN));
    printf("worst  error vs golden    : %.3e  (window %d)\n", worst, worst_i);
    printf("decision flips            : %d of %d\n\n", flips, NWIN);

    printf("kernel    confusion [[TN,FP],[FN,TP]] = [[%d,%d],[%d,%d]]\n", cm[0][0], cm[0][1], cm[1][0], cm[1][1]);
    printf("reference confusion [[TN,FP],[FN,TP]] = [[%d,%d],[%d,%d]]\n",
           cm_ref[0][0], cm_ref[0][1], cm_ref[1][0], cm_ref[1][1]);
    printf("expected  confusion [[TN,FP],[FN,TP]] = [[109,1],[0,74]]\n\n");

    const int acc_ok = (cm[0][0] == 109 && cm[0][1] == 1 && cm[1][0] == 0 && cm[1][1] == 74);
#ifdef USE_FIXED
    // fixed point may legitimately move a borderline window; the gate is the
    // confusion matrix, not bit-exactness
    const int pass = acc_ok;
    printf("%s\n", pass ? "PASS - fixed point reproduces the float confusion matrix"
                        : "FAIL - fixed point changed the confusion matrix; widen act_t or acc_t");
#else
    const int pass = acc_ok && worst < 1e-2;
    printf("%s\n", pass ? "PASS - float kernel matches the golden reference"
                        : "FAIL - check the layout header and the forward-pass order");
#endif
    return pass ? 0 : 1;
}
