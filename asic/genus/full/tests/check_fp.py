"""Generate repeatable stimuli and compare simulator output to the installed FPO v7.1 C model."""
import argparse
import ctypes as ct
import os
from pathlib import Path
import random
import struct

OPS = ("add", "mul", "div", "sqrt", "exp", "flttoflt")
LATENCY = (3, 2, 14, 14, 8, 0)


def bits(x):
    return int.from_bytes(struct.pack("<f", x), "little")


def stimuli():
    rng = random.Random(20261223)
    for _ in range(16):
        yield 0, 0, 1, 0, 0
    edge = [0, 1, 0x007fffff, 0x00800000, 0x00800001, bits(0.5),
            bits(1)-1, bits(1), bits(1)+1, bits(2), bits(2**-24),
            bits(4), 0x7f7fffff, 0x7f800000, 0x7f800001, 0x7fc00000]
    edge += [x | 0x80000000 for x in edge]
    for a in edge:
        for b in edge:
            yield a, b, 1, 1, 1
    for i in range(16000):
        a, b = rng.getrandbits(32), rng.getrandbits(32)
        if i % 4 == 0:
            a = bits(rng.uniform(-90, 90))
        elif i % 4 == 1:
            b = ((a ^ 0x80000000) + rng.choice([-1, 0, 1])) & 0xffffffff
        yield a, b, int(rng.random() > 0.16), int(rng.random() > 0.12), int(rng.random() > 0.12)
    for _ in range(16):
        yield 0, 0, 1, 0, 0


def c_model(path):
    path = path.resolve()
    if os.name == "nt":
        os.add_dll_directory(str(path.parent))
    library = ct.CDLL(str(path))
    functions = []
    for i, name in enumerate(OPS):
        out_type = ct.c_double if i == 5 else ct.c_float
        symbol = "xip_fpo_" + name + ("_d_flt" if i == 5 else "_flt")
        fn = getattr(library, symbol)
        arity = 2 if i < 3 else 1
        fn.argtypes = [ct.POINTER(out_type)] + [ct.c_float] * arity
        fn.restype = ct.c_int
        functions.append((fn, out_type, arity))
    return functions


def check(model):
    functions = c_model(model)
    pipes = [[None] * n for n in LATENCY]
    counts = [0] * 6
    max_diff = [0] * 6
    outputs = Path("fp_observed.txt").read_text().splitlines()
    vectors = list(stimuli())
    assert len(outputs) == len(vectors), (len(outputs), len(vectors))
    for cycle, ((a, b, ce, va, vb), line) in enumerate(zip(vectors, outputs)):
        valid, *values = line.split()
        for i, (fn, out_type, arity) in enumerate(functions):
            result = out_type()
            args = [ct.c_float.from_buffer_copy(x.to_bytes(4, "little")) for x in (a,b)[:arity]]
            fn(ct.byref(result), *args)
            expected = int.from_bytes(bytes(result), "little")
            entry = (va and (vb or arity == 1), expected, a, b)
            if LATENCY[i]:
                if ce:
                    pipes[i] = [entry] + pipes[i][:-1]
                entry = pipes[i][-1]
            if entry is None:
                continue
            active, reference, operand1, operand2 = entry
            assert valid[5-i] == str(int(active)), (cycle, OPS[i], "valid", valid)
            if active:
                got = int(values[i], 16)
                diff = abs(got-reference)
                # Only finite, nonzero exponential results allow 1 ULP.
                tolerance = int(i == 4 and 0x00800000 <= reference < 0x7f800000
                                and 0x00800000 <= got < 0x7f800000)
                assert diff <= tolerance, (cycle, OPS[i], hex(operand1), hex(operand2),
                                          hex(reference), hex(got))
                counts[i] += 1
                max_diff[i] = max(max_diff[i], diff)
    for name, count, delta in zip(OPS, counts, max_diff):
        print(f"{name}: {count} valid samples checked, max difference {delta} ULP")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", type=Path, help="FPO v7.1 C model DLL/shared object. Omit to generate stimuli.")
    args = parser.parse_args()
    if args.model:
        check(args.model)
    else:
        with Path("fp_stimulus.txt").open("w") as f:
            for a,b,ce,va,vb in stimuli():
                f.write(f"{a:08x} {b:08x} {ce} {va} {vb}\n")
