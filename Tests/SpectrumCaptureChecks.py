"""Detect a real separated waveform in paused native screenshots, not just state flags."""
import pathlib
import struct
import subprocess
import sys
import tempfile


def image_rows(png):
    # sips is preinstalled on macOS, so simulator CI needs no third-party package.
    with tempfile.TemporaryDirectory() as temp:
        bmp = pathlib.Path(temp) / "shot.bmp"
        subprocess.run(["sips", "-s", "format", "bmp", str(png), "--out", str(bmp)],
                       check=True, stdout=subprocess.DEVNULL)
        data = bmp.read_bytes()
    offset, = struct.unpack_from("<I", data, 10)
    width, height, _, bits, encoding = struct.unpack_from("<iiHHI", data, 18)
    if data[:2] != b"BM" or bits not in (24, 32) or encoding not in (0, 3):
        raise ValueError(f"Unsupported capture: {bits} bits, compression {encoding}")
    stride = ((width * bits + 31) // 32) * 4
    for y in range(abs(height) // 4, abs(height) * 9 // 10):
        start = offset + (height - 1 - y if height > 0 else y) * stride
        # The middle 84% avoids the frame and progress cursor. Use the green
        # channel: neutral 24% white bars against a dark background.
        step = bits // 8
        yield y, data[start + width * 8 // 100 * step + 1:start + width * 92 // 100 * step:step]


def count_bars(row):
    # Text can produce many crossings too. Require regular spacing, not just edges.
    starts = [x for x in range(1, len(row)) if row[x - 1] < 52 <= row[x]]
    if len(starts) < 60:
        return 0
    intervals = sorted(b - a for a, b in zip(starts, starts[1:]))
    period = intervals[len(intervals) // 2]
    if not len(row) / 115 <= period <= len(row) / 70:
        return 0
    return sum(abs(interval - period) <= 1 for interval in intervals)


def inspect(rows):
    run = longest = 0
    for _, row in rows:
        run = run + 1 if count_bars(row) >= 60 else 0
        longest = max(longest, run)
    return longest


def self_test():
    for scale in [2, 3]:
        width = 352 * scale
        bars = bytes(78 if (x * 104 / width) % 1 < 0.6 else 24 for x in range(width))
        rail = bytes([78]) * width
        assert inspect(enumerate([bars] * 4)) == 4
        assert inspect(enumerate([rail] * 4)) == 0
        assert inspect(enumerate([bars, rail, bars])) == 1
        assert inspect(enumerate([bytes(width)] * 4)) == 0


if __name__ == "__main__":
    self_test()
    if len(sys.argv) > 1:
        root = pathlib.Path(sys.argv[1])
        for mode in ("vinyl", "spectrum", "rail"):
            rows = inspect(image_rows(root / f"{mode}.png"))
            print(f"{mode}: {rows} contiguous waveform rows")
            if (rows >= 3) != (mode != "rail"):
                raise SystemExit(f"Unexpected rendered waveform state: {mode}")
