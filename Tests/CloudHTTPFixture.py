"""Loopback-only media fixture for the iOS simulator. No cloud accounts required."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import argparse
import array
import hashlib
import io
import json
import math
from pathlib import Path
import re
import socket
import time
import wave


def audio():
    stream = io.BytesIO()
    rate = 44100
    with wave.open(stream, "wb") as file:
        file.setparams((2, 2, rate, 0, "NONE", "not compressed"))
        for beat in range(48):
            samples = array.array("h")
            for index in range(rate // 2):
                t = index / rate
                phase = 2 * math.pi * [220, 277, 330, 440, 392, 330, 261, 330][beat % 8] * t
                chord = math.sin(phase) + 0.32 * math.sin(phase * 1.5) + 0.12 * math.sin(phase * 2)
                hit = math.sin(2 * math.pi * 68 * t) * math.exp(-40 * t)
                value = int(12500 * (chord * math.exp(-8 * t) + hit))
                samples.extend((value, value))
            file.writeframes(samples.tobytes())
    return stream.getvalue()


class Fixture(BaseHTTPRequestHandler):
    attempts = {}

    def do_GET(self):
        media = self.server.media
        key = self.path.split("?", 1)[0].strip("/")
        attempts = self.attempts[key] = self.attempts.get(key, 0) + 1
        if key == "lost" and attempts == 1:
            self.connection.shutdown(socket.SHUT_RDWR)
            self.connection.close()
            return
        if key == "slow":
            time.sleep(8)
        if key == "auth" and self.headers.get("Authorization") != "Bearer refreshed":
            self.send_error(401 if attempts == 1 else 403)
            return
        for code in (416, 429, 500, 503):
            if key == str(code) and attempts == 1:
                self.send_response(code)
                self.send_header("Retry-After", "1")
                self.end_headers()
                return
        range_header = self.headers.get("Range")
        request = re.fullmatch(r"bytes=(\d+)-(\d+)", range_header or "")
        if key == "whole" or not request:
            self.send_response(200)
        else:
            start, end = map(int, request.groups())
            end = min(end, len(media) - 1)
            if start > end:
                self.send_error(416)
                return
            self.send_response(206)
            self.send_header("Content-Range", f"bytes {start + (key == 'invalid')}-{end}/{len(media)}")
            media = media[start : end + 1]
        self.send_header("Content-Type", "audio/wav")
        self.send_header("Content-Length", str(len(media)))
        self.send_header("ETag", '"fixture01"')
        self.end_headers()
        try:
            self.wfile.write(media)
        except (BrokenPipeError, ConnectionResetError):
            pass


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("folder", type=Path)
    args = parser.parse_args()
    server = ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
    server.media = audio()
    (args.folder / "cloud.wav").write_bytes(server.media)
    (args.folder / "cloud.json").write_text(json.dumps({
        "port": server.server_port, "size": len(server.media),
        "hash": hashlib.sha256(server.media).hexdigest(),
    }))
    server.serve_forever()
