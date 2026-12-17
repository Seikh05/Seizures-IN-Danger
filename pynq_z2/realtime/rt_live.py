"""Live real-time chain on the PYNQ-Z2:
BioAmp EXG Pill -> ADS1115 (I2C) -> ARM wavelet features -> FPGA Transformer, one decision every 2 s.

One CPU core only samples the sensor (256 Hz, never interrupted); the other core does the wavelet + FPGA work.
The single live channel is copied into all 23 model inputs: this measures the REAL timing of the full
23-channel chain, but the seizure score is NOT a medical result (the model was trained on 23 different channels).
"""
import multiprocessing as mp
import time
import numpy as np
from rt_lib import FS, WIN, HOP, CH, CUT

CHB_MIT_UV = 40.4e-6   # typical spread of a CHB-MIT EEG channel in a 4 s window (median of 5 recordings)


def _sampler(adc, v, t, n, stop, err):
    try:
        t0 = time.perf_counter() + 0.05          # the clock starts here, so a slow start cannot cause a burst
        for i in range(len(v)):
            if stop.value:
                break
            target = t0 + i / FS
            while time.perf_counter() < target:
                pass
            t[i] = time.perf_counter()
            v[i] = adc.volts()
            n.value = i + 1
    except Exception as e:          # report to the main process instead of dying silently
        err.value = 1
        print("sampler error:", e, flush=True)


def run(adc, acc, cwt, seconds=60, calib_seconds=10, scale=None, show=print, on_decision=None):
    """Returns (rows, info). rows: one dict per 2 s decision.
    on_decision(row, window_uV): optional, called after each decision (e.g. to redraw a live display)."""
    ctx = mp.get_context("fork") if "fork" in mp.get_all_start_methods() else mp.get_context("spawn")
    total = int((calib_seconds + seconds) * FS) + WIN
    v, t = ctx.RawArray("d", total), ctx.RawArray("d", total)
    n, stop, err = ctx.RawValue("l", 0), ctx.RawValue("b", 0), ctx.RawValue("b", 0)
    V, T = np.frombuffer(v), np.frombuffer(t)
    p = ctx.Process(target=_sampler, args=(adc, v, t, n, stop, err), daemon=True)
    p.start()

    def wait_for(k):
        while n.value < k:
            if err.value or not p.is_alive():
                raise RuntimeError("the sensor process stopped - check the I2C wiring")
            time.sleep(0.001)

    rows = []
    try:
        c = int(calib_seconds * FS)
        show("calibrating for %d s - sit still, eyes open ..." % calib_seconds)
        wait_for(c)
        segs = [V[a:a + WIN] for a in range(0, c - WIN + 1, HOP)]
        live_spread = float(np.median([np.std(s - s.mean()) for s in segs]))
        if scale is None:
            scale = CHB_MIT_UV / live_spread
        show("live signal spread %.2f mV at the ADC -> scaled by %.3g to %.1f uV (typical CHB-MIT EEG)\n" % (
            live_spread * 1e3, scale, live_spread * scale * 1e6))
        show(" time   score  decision   latency  (wavelet + FPGA)   behind")
        e = c + WIN
        while e <= total - WIN // 2 and e <= c + int(seconds * FS):
            wait_for(e)
            seg = V[e - WIN:e].copy()
            t_last = T[e - 1]
            x = ((seg - seg.mean()) * scale).astype(np.float32)
            a = time.perf_counter()
            feats = cwt(np.tile(x, (CH, 1)))
            b = time.perf_counter()
            logit, fpga_s = acc(feats)
            done = time.perf_counter()
            behind = (n.value - e) / FS
            r = dict(end_s=(e - c) / FS, logit=logit, flagged=logit >= CUT, latency_ms=(done - t_last) * 1e3,
                     wavelet_ms=(b - a) * 1e3, fpga_ms=fpga_s * 1e3, behind_s=behind,
                     clipped=bool(seg.min() < 0.05 or seg.max() > 3.25))
            rows.append(r)
            show("%5.0f s %7.2f  %-9s %6.0f ms  (%4.0f + %4.1f ms)  %5.2f s%s" % (
                r["end_s"], logit, "SEIZURE?" if r["flagged"] else "normal", r["latency_ms"], r["wavelet_ms"],
                r["fpga_ms"], behind, "   CLIPPED" if r["clipped"] else ""))
            if on_decision is not None:
                d0 = time.perf_counter()
                on_decision(r, x * 1e6)
                r["display_ms"] = (time.perf_counter() - d0) * 1e3
            e += HOP
    finally:
        stop.value = 1
        p.join(2)
    m = n.value
    gaps = np.diff(T[:m]) * 1e3
    info = dict(samples=m, rate_hz=(m - 1) / (T[m - 1] - T[0]), gap_mean_ms=gaps.mean(), gap_worst_ms=gaps.max(),
                late_samples=int((gaps > 2 * 1e3 / FS).sum()), scale=scale, live_spread_mV=live_spread * 1e3,
                volts=V[:m].copy(), times=T[:m] - T[0], calib_s=calib_seconds)
    return rows, info


def summary(rows, info):
    lat = np.array([r["latency_ms"] for r in rows])
    wav = np.array([r["wavelet_ms"] for r in rows])
    fp = np.array([r["fpga_ms"] for r in rows])
    kept = lat.max() < HOP / FS * 1e3 and max(r["behind_s"] for r in rows) < HOP / FS
    return "\n".join([
        "decisions            %d (one every %.0f s)" % (len(rows), HOP / FS),
        "sampling             %.2f Hz, gap %.2f ms average, %.2f ms worst, %d gaps over %.1f ms" % (
            info["rate_hz"], info["gap_mean_ms"], info["gap_worst_ms"], info["late_samples"], 2 * 1e3 / FS),
        "wavelet on ARM       %.1f ms mean, %.1f ms worst (23 channels)" % (wav.mean(), wav.max()),
        "FPGA Transformer     %.2f ms mean, %.2f ms worst" % (fp.mean(), fp.max()),
        "last sample->decision %.1f ms mean, %.1f ms worst (limit %.0f ms)" % (lat.mean(), lat.max(), HOP / FS * 1e3),
        "kept up with real time: %s" % ("YES" if kept else "NO"),
        "windows flagged      %d of %d   (single channel copied to 23 inputs: NOT a medical result)" % (
            sum(r["flagged"] for r in rows), len(rows)),
        "clipped windows      %d" % sum(r["clipped"] for r in rows),
    ])
