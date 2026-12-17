"""Read a PyTorch .pth/.pt checkpoint into numpy arrays without importing torch.

A torch save file is a zip containing archive/data.pkl plus one file per storage.
We unpickle data.pkl with stubs for the torch classes and then map each tensor
onto its raw storage bytes.
"""
import io
import pickle
import sys
import zipfile

import numpy as np

DTYPES = {
    "FloatStorage": np.dtype("<f4"),
    "DoubleStorage": np.dtype("<f8"),
    "HalfStorage": np.dtype("<f2"),
    "LongStorage": np.dtype("<i8"),
    "IntStorage": np.dtype("<i4"),
    "ShortStorage": np.dtype("<i2"),
    "CharStorage": np.dtype("<i1"),
    "ByteStorage": np.dtype("<u1"),
    "BoolStorage": np.dtype("?"),
}


class _Storage:
    def __init__(self, key, dtype, numel):
        self.key, self.dtype, self.numel = key, dtype, numel


class _TensorSpec:
    def __init__(self, storage, offset, size, stride):
        self.storage, self.offset, self.size, self.stride = storage, offset, size, stride


def _rebuild_tensor_v2(storage, storage_offset, size, stride, *rest):
    return _TensorSpec(storage, storage_offset, tuple(size), tuple(stride))


def _rebuild_parameter(data, *rest):
    return data


class _Unpickler(pickle.Unpickler):
    def find_class(self, module, name):
        if name == "_rebuild_tensor_v2":
            return _rebuild_tensor_v2
        if name == "_rebuild_parameter":
            return _rebuild_parameter
        if name in DTYPES:
            return name
        if module.startswith("torch"):
            return lambda *a, **k: None
        return super().find_class(module, name)

    def persistent_load(self, pid):
        tag = pid[0]
        if tag != "storage":
            raise ValueError("unexpected persistent id %r" % (tag,))
        storage_cls, key, _location, numel = pid[1], pid[2], pid[3], pid[4]
        name = storage_cls if isinstance(storage_cls, str) else getattr(storage_cls, "__name__", "FloatStorage")
        return _Storage(str(key), DTYPES.get(name, np.dtype("<f4")), int(numel))


def load(path):
    zf = zipfile.ZipFile(path)
    names = zf.namelist()
    pkl = [n for n in names if n.endswith("data.pkl")][0]
    prefix = pkl[: -len("data.pkl")]
    obj = _Unpickler(io.BytesIO(zf.read(pkl))).load()

    cache = {}

    def raw(storage):
        if storage.key not in cache:
            for cand in (prefix + "data/" + storage.key, prefix + storage.key):
                if cand in names:
                    cache[storage.key] = zf.read(cand)
                    break
            else:
                raise KeyError("storage %s not in archive" % storage.key)
        return cache[storage.key]

    def materialise(spec):
        buf = raw(spec.storage)
        flat = np.frombuffer(buf, dtype=spec.storage.dtype)
        n = int(np.prod(spec.size)) if spec.size else 1
        start = spec.offset
        return np.lib.stride_tricks.as_strided(
            flat[start:],
            shape=spec.size,
            strides=tuple(s * spec.storage.dtype.itemsize for s in spec.stride),
        ).copy() if spec.size else flat[start : start + 1].reshape(())

    def walk(o):
        if isinstance(o, _TensorSpec):
            return materialise(o)
        if isinstance(o, dict):
            return {k: walk(v) for k, v in o.items()}
        return o

    return walk(obj)


if __name__ == "__main__":
    sd = load(sys.argv[1])
    if not isinstance(sd, dict):
        print("top level is", type(sd))
        raise SystemExit(1)
    # a checkpoint may wrap the state dict
    if not any(isinstance(v, np.ndarray) for v in sd.values()):
        print("keys at top level:", list(sd.keys()))
        for k, v in sd.items():
            if isinstance(v, dict) and any(isinstance(x, np.ndarray) for x in v.values()):
                print("--> using nested dict:", k)
                sd = v
                break
    total = 0
    print("%-46s %-18s %10s  %s" % ("name", "shape", "count", "min / max"))
    for k, v in sd.items():
        if not isinstance(v, np.ndarray):
            print("%-46s (not a tensor: %r)" % (k, type(v)))
            continue
        total += v.size
        print("%-46s %-18s %10d  % .5f / % .5f" % (k, str(v.shape), v.size, v.min(), v.max()))
    print("\nTOTAL PARAMETERS: %d  (float32 = %d bytes)" % (total, total * 4))
