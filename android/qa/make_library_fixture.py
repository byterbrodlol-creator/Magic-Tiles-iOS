#!/usr/bin/env python3
"""Regenerate the original, synthetic Android import fixtures; no downloaded media.

Requires an ffmpeg build with the sine source and libmp3lame encoder.
Codec versions can change the encoded MP3 bytes, so tests compare copies
and metadata rather than pinning a specific ffmpeg version's file hash.
"""
from pathlib import Path
import struct
import sys
import subprocess
import zlib


EMBEDDED = "[00:00.15]Первый\n[00:00.75]Lumière"
EDITED = "[00:00.10]Новая\n[00:00.90]Sound"


def frame(tag, value):
    return tag.encode("ascii") + struct.pack(">I", len(value)) + b"\0\0" + value


def png_chunk(tag, body):
    data = tag + body
    return struct.pack(">I", len(body)) + data + struct.pack(">I", zlib.crc32(data))


def cover():
    # 24x24, two original flat color fields.
    pixels = b"".join(
        b"\0" + bytes([220, 30, 45]) * 12 + bytes([15, 70, 190]) * 12
        for _ in range(24)
    )
    return (
        b"\x89PNG\r\n\x1a\n"
        + png_chunk(b"IHDR", struct.pack(">IIBBBBB", 24, 24, 8, 2, 0, 0, 0))
        + png_chunk(b"IDAT", zlib.compress(pixels))
        + png_chunk(b"IEND", b"")
    )


def main(out):
    audio = subprocess.run(
        [
            "ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi",
            "-i", "sine=frequency=523.25:sample_rate=44100:duration=1.2",
            "-ac", "1", "-c:a", "libmp3lame", "-b:a", "64k", "-map_metadata", "-1",
            "-id3v2_version", "0", "-write_id3v1", "0", "-write_xing", "0",
            "-f", "mp3", "pipe:1",
        ],
        stdout=subprocess.PIPE,
        check=True,
    ).stdout
    assert audio.startswith(b"\xff") and len(audio) < 20_000
    body = b"".join(
        frame(tag, b"\0" + val.encode("latin-1"))
        for tag, val in {
            "TIT2": "Blue Signal",
            "TPE1": "Fixture Artist",
            "TALB": "Fixture Record",
            "TCON": "Synth",
            "TYER": "2042",
        }.items()
    )
    body += frame("USLT", b"\x01eng\xff\xfe\0\0\xff\xfe" + EMBEDDED.encode("utf-16-le"))
    body += frame("APIC", b"\0image/png\0\x03\0" + cover())
    size = bytes((len(body) >> shift) & 127 for shift in (21, 14, 7, 0))
    out.mkdir(parents=True, exist_ok=True)
    (out / "tagged-signal.mp3").write_bytes(b"ID3\x03\0\0" + size + body + audio)
    (out / "edited.lyrics.lrc").write_bytes(b"\xff\xfe" + EDITED.encode("utf-16-le"))


if __name__ == "__main__":
    main(Path(sys.argv[1]))
