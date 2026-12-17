"""Raw EEG -> Morlet scalogram -> normalise -> FPGA Transformer (PYNQ-Z2)."""
import time
import numpy as np

FS, WIN, HOP, CH, SC = 256, 1024, 512, 23, 32      # 4 s windows, a new one every 2 s
THRESHOLD = 0.9063416912442429   # new Kaggle model (epoch 10)
CUT = float(np.log(THRESHOLD / (1 - THRESHOLD)))   # same decision, applied to the logit


def read_edf(path):
    """Plain EDF reader. Returns (data in volts [23, samples], labels, sampling rate)."""
    with open(path, "rb") as f:
        h = f.read(256)
        hdr, nrec, dur, ns = int(h[184:192]), int(h[236:244]), float(h[244:252]), int(h[252:256])
        s = f.read(256 * ns)
        raw = np.frombuffer(f.read(), dtype="<i2")
    if hdr != 256 * (ns + 1):
        raise ValueError("unexpected EDF header size")
    pos = 0

    def field(w):
        nonlocal pos
        v = [s[pos + i * w: pos + (i + 1) * w].decode("latin-1").strip() for i in range(ns)]
        pos += w * ns
        return v

    labels = field(16)
    field(80)
    units = field(8)
    pmin, pmax, dmin, dmax = [np.array(field(8), float) for _ in range(4)]
    field(80)
    spr = np.array(field(8), int)
    if len(set(spr)) != 1:
        raise ValueError("channels have different sampling rates")
    n = spr[0]
    if raw.size < nrec * ns * n:
        raise ValueError("EDF file is incomplete: download and upload it again")
    if any(u.lower() != "uv" for u in units[:CH]):
        raise ValueError("expected microvolt channels, found %s" % sorted(set(units[:CH])))
    d = raw[:nrec * ns * n].reshape(nrec, ns, n)
    gain = (pmax - pmin) / (dmax - dmin)
    out = np.empty((min(ns, CH), nrec * n), np.float32)
    for c in range(out.shape[0]):
        out[c] = ((d[:, c, :].ravel() - dmin[c]) * gain[c] + pmin[c]) * 1e-6
    return out, labels, n / dur


class Scalogram:
    """Same numbers as step04_extract_scalogram.py (pywt 'morl', scales 1-32), using FFTs."""
    NFFT = 2048

    def __init__(self, path="cwt_filters.npz"):
        z = np.load(path)
        self.H = np.fft.rfft(z["filters"], self.NFFT, axis=1)
        self.start = z["start"]

    def __call__(self, window):
        X = np.fft.rfft(window, self.NFFT, axis=1)
        out = np.empty((window.shape[0], SC), np.float32)
        for s in range(SC):
            c = np.fft.irfft(X * self.H[s], self.NFFT, axis=1)
            c = c[:, self.start[s]:self.start[s] + WIN]
            out[:, s] = np.mean(c * c, axis=1)
        return out


class Accelerator:
    CTRL, WEIGHTS, FEAT_IN, LOGIT_OUT = 0x00, 0x10, 0x18, 0x20

    def __init__(self, ol):
        from pynq import allocate
        self.ip = ol.transformer_axi_top_0
        W = np.fromfile("weights.bin", dtype=np.float32)
        assert W.size == 602369, "weights.bin is the wrong size"
        self.w = allocate(shape=W.shape, dtype=np.float32)
        self.f = allocate(shape=(CH * SC,), dtype=np.float32)
        self.o = allocate(shape=(1,), dtype=np.float32)
        self.w[:] = W
        self.w.flush()
        nz = np.load("normalization.npz")
        self.mean, self.std = nz["mean"].reshape(CH, SC), nz["std"].reshape(CH, SC)
        self.ip.write(self.WEIGHTS, self.w.physical_address)
        self.ip.write(self.FEAT_IN, self.f.physical_address)
        self.ip.write(self.LOGIT_OUT, self.o.physical_address)

    def __call__(self, features, timeout=5.0):
        """features: raw (23, 32) scalogram. Returns (logit, accelerator seconds)."""
        z = (np.log10(np.maximum(features, 1e-20)) - self.mean) / self.std
        self.f[:] = z.astype(np.float32).ravel()
        self.f.flush()
        t0 = time.perf_counter()
        self.ip.write(self.CTRL, 1)
        while not (self.ip.read(self.CTRL) & 0x2):
            if time.perf_counter() - t0 > timeout:
                raise TimeoutError("accelerator did not finish")
        dt = time.perf_counter() - t0
        self.o.invalidate()
        return float(self.o[0]), dt


class ADS1115:
    """ADS1115 on the Arduino I2C pins: single-ended A0, +/-4.096 V range, 860 samples/s."""
    LSB = 4.096 / 32768

    def __init__(self, iic, address=0x48):
        self.iic, self.a = iic, address
        self.rx = iic._ffi.new("unsigned char[2]")
        cfg = 0xC2E3
        self._send([0x01, cfg >> 8, cfg & 0xFF])
        self._send([0x01])
        got = self._recv()
        if (got & 0x7FFF) != (cfg & 0x7FFF):
            raise RuntimeError("wrong config read back: 0x%04X. Is this really an ADS1115?" % got)
        self._send([0x00])                      # from now on every read is a conversion
        time.sleep(0.01)

    def _send(self, b):
        self.iic.send(self.a, self.iic._ffi.new("unsigned char[]", b), len(b), 0)

    def _recv(self):
        self.iic.receive(self.a, self.rx, 2, 0)
        return (self.rx[0] << 8) | self.rx[1]

    def volts(self):
        v = self._recv()
        return (v - 65536 if v & 0x8000 else v) * self.LSB

    def record(self, seconds, fs=FS):
        """Evenly timed samples. Returns (volts, actual sample times)."""
        n = int(seconds * fs)
        v, t = np.empty(n), np.empty(n)
        t0 = time.perf_counter() + 0.01
        for i in range(n):
            while time.perf_counter() - t0 < i / fs:
                pass
            t[i] = time.perf_counter() - t0
            v[i] = self.volts()
        return v, t
