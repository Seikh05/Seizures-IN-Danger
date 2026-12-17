// Host-side stand-in for Vitis HLS <ap_fixed.h>, for accuracy experiments only.
// Models word length, integer bits, rounding and overflow on assignment.
// Not bit-exact in every corner, but faithful enough to choose widths before
// committing to a synthesis run.
#ifndef AP_FIXED_SIM_H
#define AP_FIXED_SIM_H

#include <cmath>

enum ap_q_mode { AP_TRN, AP_RND, AP_RND_CONV };
enum ap_o_mode { AP_WRAP, AP_SAT };

template <int W, int I, int Q = AP_TRN, int O = AP_WRAP>
class ap_fixed {
public:
    double v;

    ap_fixed() : v(0.0) {}
    ap_fixed(double x) : v(quant(x)) {}

    // from another ap_fixed of any width: re-quantise to this type
    template <int W2, int I2, int Q2, int O2>
    ap_fixed(const ap_fixed<W2, I2, Q2, O2> &o) : v(quant(o.v)) {}

    operator double() const { return v; }

    ap_fixed &operator=(double x) { v = quant(x); return *this; }
    ap_fixed &operator+=(double x) { v = quant(v + x); return *this; }
    ap_fixed &operator-=(double x) { v = quant(v - x); return *this; }
    ap_fixed &operator*=(double x) { v = quant(v * x); return *this; }

    static double quant(double x)
    {
        const int F = W - I;
        const double scale = std::ldexp(1.0, F);
        double u = x * scale;

        if (Q == AP_TRN) u = std::floor(u);
        else             u = std::floor(u + 0.5);        // AP_RND / AP_RND_CONV

        const double lim = std::ldexp(1.0, W - 1);
        if (O == AP_SAT) {
            if (u >  lim - 1.0) u =  lim - 1.0;
            if (u < -lim)       u = -lim;
        } else {                                          // AP_WRAP
            const double m = 2.0 * lim;
            u = u - m * std::floor((u + lim) / m);
        }
        return u / scale;
    }
};

#endif // AP_FIXED_SIM_H
