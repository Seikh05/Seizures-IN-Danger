"""Precision, sensitivity and false alarms over all scored recordings.
The alarm rule (1, 2 or 3 flagged windows in a row) is chosen on the VALIDATION recordings only,
then applied once to the TEST recordings. The trained threshold is never changed.
    python 3_score.py              current model
    python 3_score.py new_model    retrained model (threshold from new_model\\threshold.json)
"""
import csv, glob, json, os, sys
import numpy as np
import rt_lib as r

os.chdir(os.path.dirname(os.path.abspath(__file__)))
R = json.load(open("recordings.json"))
MODEL = sys.argv[1] if len(sys.argv) > 1 else "."
RES = os.path.join(MODEL, "results_pc")
CUT = r.CUT
if MODEL != ".":
    CUT = json.load(open(os.path.join(MODEL, "threshold.json")))["logit_cut"]
pct = lambda a, b: "%6.2f %%" % (100 * a / b) if b else "   n/a  "


def runs(mask, join=1):
    """Groups of flagged windows; windows up to `join` steps apart belong to one group."""
    i = np.flatnonzero(mask)
    return np.split(i, np.flatnonzero(np.diff(i) > join) + 1) if len(i) else []


def score(names, k):
    s = dict(TP=0, FN=0, FP=0, TN=0, seizures=0, found=0, false_alarms=0, hours=0.0, delays=[])
    for n in names:
        p = np.load(os.path.join(RES, n + ".npy")) >= CUT
        t = np.zeros(len(p), bool)
        t[R[n]["seizure_windows"]] = True
        c = np.convolve(p, np.ones(k, int))[:len(p)]
        alarm = c >= k                                          # last k windows all flagged
        s["TP"] += int((alarm & t).sum()); s["FN"] += int((~alarm & t).sum())
        s["FP"] += int((alarm & ~t).sum()); s["TN"] += int((~alarm & ~t).sum())
        for e in runs(t):
            s["seizures"] += 1
            hit = e[alarm[e]]
            if len(hit):
                s["found"] += 1
                s["delays"].append((hit[0] - e[0]) * 2)         # seconds after the first seizure window
        # false alarms less than 10 s apart count as one: next start - previous end < 10 s -> under 7 steps
        s["false_alarms"] += len(runs(alarm & ~t, 6))
        s["hours"] += R[n]["hours"]
    return s


def show(title, s):
    print("\n" + title)
    print("  windows      TP %d  FN %d  FP %d  TN %d   (%.1f hours)" % (s["TP"], s["FN"], s["FP"], s["TN"], s["hours"]))
    print("  precision    %s    sensitivity %s    specificity %s" % (
        pct(s["TP"], s["TP"] + s["FP"]), pct(s["TP"], s["TP"] + s["FN"]), pct(s["TN"], s["TN"] + s["FP"])))
    print("  seizures     %d of %d detected    false alarms %d = %.2f per hour" % (
        s["found"], s["seizures"], s["false_alarms"], s["false_alarms"] / s["hours"]))


if __name__ == "__main__":
    print("model folder: %s   threshold %.6f (logit %.4f)" % (os.path.abspath(MODEL), 1 / (1 + np.exp(-CUT)), CUT))
    done = {n for n in R if os.path.exists(os.path.join(RES, n + ".npy"))}
    sets = {}
    for sp in ("validation", "test"):
        every = [n for n in R if R[n]["split"] == sp]
        sets[sp] = [n for n in every if n in done]
        print("%-10s %d of %d recordings scored%s" % (sp, len(sets[sp]), len(every),
              "" if len(sets[sp]) == len(every) else "   <-- PARTIAL: do not report these numbers as final"))
    if not all(sets.values()):
        raise SystemExit("Score at least one validation and one test recording first.")

    V = {k: score(sets["validation"], k) for k in (1, 2, 3)}
    for k in V:
        show("VALIDATION, alarm after %d flagged window(s) in a row" % k, V[k])
    best = min(V, key=lambda k: (-V[k]["found"], V[k]["false_alarms"], k))
    print("\nRule chosen on validation (most seizures found, then fewest false alarms): %d in a row" % best)
    base = score(sets["test"], 1)
    show("TEST, original system (1 window)", base)
    if best != 1:
        show("TEST, with the chosen rule (%d in a row)" % best, score(sets["test"], best))

    with open(os.path.join(MODEL, "per_recording.csv"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow("split recording hours TP FN FP TN seizures found false_alarms".split())
        for sp in sets:
            for n in sets[sp]:
                s = score([n], 1)
                w.writerow([sp, n, R[n]["hours"]] + [s[c] for c in ("TP", "FN", "FP", "TN", "seizures", "found", "false_alarms")])
    print("\nPer-recording table (original system) saved to %s" % os.path.join(MODEL, "per_recording.csv"))

    kl = os.path.join(MODEL, "kaggle_logits.npz")
    if os.path.exists(kl):
        K = np.load(kl)
        both = [n for n in done if n in K.files]
        d = [np.abs(K[n] - np.load(os.path.join(RES, n + ".npy"))) for n in both]
        flips = sum(int(((K[n] >= CUT) != (np.load(os.path.join(RES, n + ".npy")) >= CUT)).sum()) for n in both)
        print("Kaggle (float) vs FPGA fixed-point on the PC: %d recordings, largest score difference %.4f, "
              "different decisions %d of %d windows" % (len(both), max(x.max() for x in d), flips, sum(len(x) for x in d)))

    for f in sorted(glob.glob(os.path.join(MODEL, "results_board", "*.csv"))):
        n = os.path.basename(f)[:-4]
        if n in done:
            b, p = np.loadtxt(f, delimiter=",")[:, 1], np.load(os.path.join(RES, n + ".npy"))
            print("board check  %-14s %d windows, largest score difference %.4f, different decisions %d" % (
                n, len(b), np.abs(b - p).max(), ((b >= CUT) != (p >= CUT)).sum()))
