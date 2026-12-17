"""Score every recording in edf\\ with the FPGA kernel source compiled for the PC.
Same wavelet code and same fixed-point arithmetic as the board. Finished recordings are skipped.
    python 2_run_on_pc.py              current model (weights.bin here)  -> results_pc\\
    python 2_run_on_pc.py new_model    retrained model in new_model\\    -> new_model\\results_pc\\
"""
import concurrent.futures as cf, json, os, subprocess, sys, time
import numpy as np
import rt_lib as r

os.chdir(os.path.dirname(os.path.abspath(__file__)))
R = json.load(open("recordings.json"))


def one(name, model="."):
    t = time.time()
    eeg, _, fs = r.read_edf("edf/" + name)
    assert fs == r.FS and eeg.shape[0] == r.CH
    cwt = r.Scalogram()
    nz = np.load(os.path.join(model, "normalization.npz"))
    mean, std = nz["mean"].reshape(r.CH, r.SC), nz["std"].reshape(r.CH, r.SC)
    starts = np.arange(0, eeg.shape[1] - r.WIN + 1, r.HOP)
    assert len(starts) == R[name]["windows"], (name, len(starts), R[name]["windows"])
    z = np.empty((len(starts), r.CH, r.SC), np.float32)
    for k, s in enumerate(starts):
        z[k] = (np.log10(np.maximum(cwt(eeg[:, s:s + r.WIN]), 1e-20)) - mean) / std
    res = os.path.join(model, "results_pc")
    a, b = os.path.join(res, name + ".in"), os.path.join(res, name + ".out")
    z.tofile(a)
    subprocess.run([os.path.abspath("kernel_pc.exe"), os.path.join(model, "weights.bin"), a, b], check=True)
    np.save(os.path.join(res, name + ".npy"), np.fromfile(b, np.float32))
    os.remove(a)
    os.remove(b)
    return name, len(starts), time.time() - t


if __name__ == "__main__":
    model = sys.argv[1] if len(sys.argv) > 1 else "."
    for f in ("weights.bin", "normalization.npz"):
        if not os.path.exists(os.path.join(model, f)):
            raise SystemExit("%s is missing in folder %s" % (f, model))
    res = os.path.join(model, "results_pc")
    os.makedirs(res, exist_ok=True)
    ready = [n for n in R if os.path.exists("edf/" + n) and os.path.getsize("edf/" + n) == R[n]["bytes"]]
    todo = [n for n in ready if not os.path.exists(os.path.join(res, n + ".npy"))]
    todo.sort(key=lambda n: (not R[n]["seizure_windows"], R[n]["split"]))
    n_proc = max(1, min(5, (os.cpu_count() or 2) - 2))
    print("model folder: %s" % os.path.abspath(model))
    print("%d recordings here, %d still to score, using %d processes" % (len(ready), len(todo), n_proc))
    t0 = time.time()
    with cf.ProcessPoolExecutor(n_proc) as ex:
        for k, f in enumerate(cf.as_completed([ex.submit(one, n, model) for n in todo]), 1):
            name, n, dt = f.result()
            print("%3d/%d  %-14s %5d windows  %4.0f s   (total %.1f min)" % (k, len(todo), name, n, dt, (time.time() - t0) / 60), flush=True)
    print("Done. Now run: python 3_score.py" + ("" if model == "." else " " + model))
