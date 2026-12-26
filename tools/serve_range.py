#!/usr/bin/env python3
"""Tiny static file server with single-range Range support (for resume tests).

Usage: python3 scripts/serve_range.py [--dir dist-data] [--port 18080]
Serves manifest.json / manifest.local.json / *.tar.gz on 127.0.0.1:18080.
"""
from __future__ import annotations

import argparse
import os
import re
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import unquote, urlparse

ROOT = Path(__file__).resolve().parent.parent
RANGE_RE = re.compile(r"bytes=(\d*)-(\d*)$")


class Handler(BaseHTTPRequestHandler):
    directory: Path = ROOT / "dist-data"
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt: str, *args) -> None:  # quieter logs
        print("%s - %s" % (self.address_string(), fmt % args))

    def _resolve(self) -> Path | None:
        rel = unquote(urlparse(self.path).path).lstrip("/")
        if not rel:
            return None
        target = (self.directory / rel).resolve()
        try:
            target.relative_to(self.directory.resolve())
        except ValueError:
            return None
        return target if target.is_file() else None

    def _serve(self, send_body: bool) -> None:
        path = self._resolve()
        if path is None:
            self.send_error(404)
            return
        size = path.stat().st_size
        ctype = "application/json" if path.suffix == ".json" else "application/gzip"
        range_header = self.headers.get("Range")
        start, end = 0, size - 1
        status = 200
        if range_header:
            m = RANGE_RE.fullmatch(range_header.strip())
            if m:
                if m.group(1):
                    start = int(m.group(1))
                    end = int(m.group(2)) if m.group(2) else size - 1
                elif m.group(2):
                    start = max(0, size - int(m.group(2)))
                if start >= size or start > end:
                    self.send_response(416)
                    self.send_header("Content-Range", f"bytes */{size}")
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                end = min(end, size - 1)
                status = 206
        length = end - start + 1
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(length))
        if status == 206:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.end_headers()
        if not send_body:
            return
        with path.open("rb") as fh:
            fh.seek(start)
            remaining = length
            while remaining > 0:
                chunk = fh.read(min(65536, remaining))
                if not chunk:
                    break
                try:
                    self.wfile.write(chunk)
                except BrokenPipeError:
                    return
                remaining -= len(chunk)

    def do_GET(self) -> None:
        self._serve(True)

    def do_HEAD(self) -> None:
        self._serve(False)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--dir", type=Path, default=ROOT / "dist-data")
    parser.add_argument("--port", type=int, default=18080)
    args = parser.parse_args()
    Handler.directory = args.dir.resolve()
    server = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    print(f"serving {Handler.directory} at http://127.0.0.1:{args.port}/ (Range supported)")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
