"""Check rendered waveforms and Apple-player safe-area backgrounds in simulator PNGs."""
import pathlib
import struct
import subprocess
import sys
import tempfile
from statistics import median


# The reported seam spans 11 levels in one channel. Simulator captures of
# the smooth gradient vary by 1 level over the same three-pixel distance.
SEAM_THRESHOLD = 7


def bitmap(png):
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
    return data, width, height, bits, stride, offset


def image_rows(png):
    data, width, height, bits, stride, offset = bitmap(png)
    for y in range(abs(height) // 4, abs(height) * 9 // 10):
        start = offset + (height - 1 - y if height > 0 else y) * stride
        # The middle 84% avoids the frame and progress cursor. Use the green
        # channel: neutral 24% white bars against a dark background.
        step = bits // 8
        yield y, data[start + width * 8 // 100 * step + 1:start + width * 92 // 100 * step:step]


def safe_area_edge_lights(bmp):
    """Sample away from the rounded corners, island, label glyphs and home indicator."""
    data, width, signed_height, bits, stride, offset = bmp
    height = abs(signed_height)
    def row_light(fraction):
        y = min(height - 1, int(height * fraction))
        row = offset + (height - 1 - y if signed_height > 0 else y) * stride
        pixels = []
        for ratio in (0.18, 0.25, 0.31, 0.69, 0.75, 0.82):
            start = row + int(width * ratio) * (bits // 8)
            pixels.append(max(data[start:start+3]))
        return sorted(pixels)[len(pixels) // 2]
    # The synthetic fixture has saturated colored artwork. Pure black bars
    # covering either safe area must fail, regardless of central artwork.
    return (row_light(0.010), row_light(0.990))


def backdrop_edge(bmp):
    """Return the largest sustained color step and its x coordinate."""
    data, width, signed_height, bits, stride, offset = bmp
    height, step = abs(signed_height), bits // 8
    # Portrait strip between status icons and artwork, excluding the grabber.
    ys = [height * n // 1000 for n in range(66, 109, 4)]
    rows = [offset + (height - 1 - y if signed_height > 0 else y) * stride for y in ys]
    # A three-pixel span catches antialiased edges. Take the median of signed
    # deltas so dithering and isolated highlights do not look like a seam.
    gap = 3
    return max(
        (abs(median(data[r + i + gap * step] - data[r + i] for r in rows)), x)
        for left, right in ((4, 42), (58, 96))
        for x in range(width * left // 100, width * right // 100 - gap)
        for i in range(x * step, x * step + 3)
    )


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

    # Cover both BMP row orientations. Each singular black bar must be detected,
    # even with a bright, unobstructed center and a white status/home glyph.
    for sign in (-1, 1):
        for black_top, black_bottom in [(False, False), (True, False), (False, True)]:
            w, h = 100, 200
            rows = []
            for y in range(h):
                dark = (black_top and y < 9) or (black_bottom and y >= h-8)
                row = bytearray((b"\0\0\0" if dark else bytes((35, 18, 70))) * w)
                row[3*45:3*55] = bytes([255]) * 30
                rows.append(row)
            bmp = (b"".join(rows if sign == -1 else reversed(rows)), w, sign*h, 24, 3*w, 0)
            top, bottom = safe_area_edge_lights(bmp)
            assert (top <= 8, bottom <= 8) == (black_top, black_bottom)

        # A dithered gradient, a bright grabber, status icons and cover edges
        # should pass. A subtle vertical step in either shoulder should fail.
        w, h = 200, 400
        for seam in (None, 44, 157):
            rows = []
            for y in range(h):
                row = bytearray()
                for x in range(w):
                    light = 50 + x // 3 + (x + y) % 2
                    if seam and x >= seam and 24 <= y < 44:
                        light -= 10
                    if 92 <= x < 108 or ((y < 22 or y >= 54 or y == 32) and 20 <= x < 180):
                        light = 255
                    row.extend((light, light, light, 255))
                rows.append(row)
            bmp = (b"".join(rows if sign == -1 else reversed(rows)), w, sign*h, 32, 4*w, 0)
            delta, x = backdrop_edge(bmp)
            assert (delta >= SEAM_THRESHOLD) == (seam is not None)
            assert seam is None or x < seam <= x + 3


if __name__ == "__main__":
    self_test()
    if len(sys.argv) > 1:
        root = pathlib.Path(sys.argv[1])
        for mode in ("vinyl", "spectrum", "rail"):
            rows = inspect(image_rows(root / f"{mode}.png"))
            print(f"{mode}: {rows} contiguous waveform rows")
            if (rows >= 3) != (mode != "rail"):
                raise SystemExit(f"Unexpected rendered waveform state: {mode}")
        for mode in ("classic", "liquid"):
            bmp = bitmap(root / f"{mode}.png")
            top, bottom = safe_area_edge_lights(bmp)
            print(f"{mode}: safe-area edge light levels: {top}, {bottom}")
            if min(top, bottom) <= 8:
                raise SystemExit(f"{mode}: black band across player safe area")
            delta, x = backdrop_edge(bmp)
            print(f"{mode}: strongest backdrop edge at x={x}, color step {delta}")
            if delta >= SEAM_THRESHOLD:
                raise SystemExit(f"{mode}: vertical seam in player background at x={x}")
