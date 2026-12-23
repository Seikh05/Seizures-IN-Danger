"""Prepare/check two labeled windows from the project HLS testbench."""
import argparse
from pathlib import Path
import struct

HLS = Path(__file__).resolve().parents[4] / "hls" / "src"
WINDOWS = (0, 7)
CUTOFF = 3.2598


def prepare():
    weights = (HLS / "weights.bin").read_bytes()
    assert len(weights) == 602369 * 4
    with Path("weights.hex").open("w") as output:
        for (word,) in struct.iter_unpack("<I", weights):
            output.write(f"{word:08x}\n")
    data = (HLS / "test_input.dat").read_text().split()
    assert len(data) == 184 * 736
    with Path("features.hex").open("w") as output:
        for index in WINDOWS:
            for value in data[index*736:(index+1)*736]:
                word, = struct.unpack("<I", struct.pack("<f", float(value)))
                output.write(f"{word:08x}\n")


def check():
    reference = list(map(float, (HLS / "golden_logits.dat").read_text().split()))
    words = Path("logits.hex").read_text().split()
    assert len(words) == len(WINDOWS)
    for index, word in zip(WINDOWS, words):
        actual, = struct.unpack(">f", bytes.fromhex(word))
        expected = reference[index]
        assert abs(actual-expected) <= 0.021, (index, actual, expected)
        assert (actual >= CUTOFF) == (expected >= CUTOFF)
        print(f"Window {index}: RTL {actual:.8f}, float reference {expected:.8f}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    check() if args.check else prepare()
