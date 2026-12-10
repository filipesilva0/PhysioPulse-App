#!/usr/bin/env python3
"""A tiny HTTP server that serves one file of random bytes at /file and honours Range, for the Whisper download test
in src-tauri/src/local_ai.rs (whisper_fetch_resumes). Usage: range_server.py [port] [size_bytes]"""
import os, re, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
DATA = os.urandom(int(sys.argv[2]) if len(sys.argv) > 2 else 5_000_000)

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        m = re.match(r"bytes=(\d+)-$", self.headers.get("Range", ""))
        start = int(m.group(1)) if m else 0
        if start >= len(DATA) and m:
            self.send_response(416); self.send_header("Content-Range", f"bytes */{len(DATA)}"); self.end_headers(); return
        body = DATA[start:]
        self.send_response(206 if m else 200)
        if m: self.send_header("Content-Range", f"bytes {start}-{len(DATA)-1}/{len(DATA)}")
        self.send_header("Content-Length", str(len(body))); self.end_headers()
        self.wfile.write(body)

ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
