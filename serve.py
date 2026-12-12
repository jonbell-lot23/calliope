#!/usr/bin/env python3
"""Static file server for Calliope with HTTP Range support.

`python3 -m http.server` always answers 200 with the whole file. A browser can
then never seek inside a long MP3 (Reality Is Broken is one 583 MB file), so
resuming at 6h 29m silently lands at 0:00 and the next autosave overwrites the
saved place. Vercel and every real CDN answer Range requests; this does the same
locally.

    python3 serve.py [port] [--bind ADDRESS]

Binds to loopback by default (books.json can list private books); pass
--bind 0.0.0.0 to reach it from a phone on the same network.
"""
import os
import re
import sys
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

RANGE_RE = re.compile(r"^bytes=(\d*)-(\d*)$")


class _Slice:
    """File-like view of the first `length` bytes from the current position."""

    def __init__(self, f, length):
        self.f, self.left = f, length

    def read(self, n=-1):
        if self.left <= 0:
            return b""
        n = self.left if n is None or n < 0 else min(n, self.left)
        data = self.f.read(n)
        self.left -= len(data)
        return data

    def close(self):
        self.f.close()


class RangeHandler(SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Accept-Ranges", "bytes")
        super().end_headers()

    def send_head(self):
        header = self.headers.get("Range")
        path = self.translate_path(self.path)
        if not header or not os.path.isfile(path):
            return super().send_head()
        m = RANGE_RE.match(header.strip())
        if not m or (m.group(1) == "" and m.group(2) == ""):
            return super().send_head()  # multi-range or malformed: ignore, send it all
        size = os.path.getsize(path)
        first, last = m.groups()
        if first == "":  # suffix range: the final N bytes
            start, end = max(0, size - int(last)), size - 1
        else:
            start = int(first)
            end = min(int(last), size - 1) if last else size - 1
        if start >= size or start > end:
            self.send_response(416)
            self.send_header("Content-Range", f"bytes */{size}")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return None
        f = open(path, "rb")
        f.seek(start)
        self.send_response(206)
        self.send_header("Content-Type", self.guess_type(path))
        self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.send_header("Content-Length", str(end - start + 1))
        self.send_header("Last-Modified", self.date_time_string(os.path.getmtime(path)))
        self.end_headers()
        return _Slice(f, end - start + 1)


def main():
    args = sys.argv[1:]
    bind = "127.0.0.1"
    if "--bind" in args:
        i = args.index("--bind")
        bind = args[i + 1]
        del args[i:i + 2]
    port = int(args[0]) if args else int(os.environ.get("PORT", 8765))
    os.chdir(os.path.dirname(os.path.abspath(__file__)))
    with ThreadingHTTPServer((bind, port), RangeHandler) as srv:
        print(f"Calliope on http://{'localhost' if bind == '127.0.0.1' else bind}:{port}/ (Range requests on)")
        try:
            srv.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
