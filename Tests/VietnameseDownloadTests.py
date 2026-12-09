#!/usr/bin/env python3
"""Real loopback HTTP regression server; never downloads production model weights."""
import http.server
import pathlib
import subprocess
import tempfile
import threading
import os

ROOT = pathlib.Path(__file__).resolve().parents[1]
PAYLOAD = b"Vietnamese model fixture. " * 400_000
requests = []
interrupted = False

class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        header = self.headers.get("Range")
        requests.append((self.path, header))
        global interrupted
        start, end = map(int, header.removeprefix("bytes=").split("-"))
        if self.path == "/interrupt" and start > 0 and not interrupted:
            interrupted = True
            self.send_error(503)
            return
        if self.path == "/ignore":
            body = PAYLOAD
            self.send_response(200)
        else:
            body = PAYLOAD[start:end + 1]
            if self.path == "/corrupt":
                body = b"!" * len(body)
            self.send_response(206)
            content_start = 0 if self.path == "/bad-range" else start
            self.send_header("Content-Range", f"bytes {content_start}-{end}/{len(PAYLOAD)}")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *_):
        pass

subprocess.run(["swiftc", "-swift-version", "6", "-strict-concurrency=complete", "-parse-as-library",
                "Tests/VietnameseModelTests.swift", "JustSay/Core/Whisper/ModelManager.swift",
                "-o", "build/vietnamese-model-tests"], cwd=ROOT, check=True)
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
thread = threading.Thread(target=server.serve_forever, daemon=True)
thread.start()
try:
    with tempfile.TemporaryDirectory(prefix="vietnamese-model-", dir=os.environ.get("TMPDIR")) as directory:
        subprocess.run([str(ROOT / "build/vietnamese-model-tests"), directory,
                        f"http://127.0.0.1:{server.server_port}"], check=True)
    first_end = 73 + 8 * 1024 * 1024 - 1
    assert ("/range", f"bytes=73-{first_end}") in requests, requests
    assert ("/ignore", f"bytes=73-{first_end}") in requests, requests
    assert requests.count(("/interrupt", f"bytes=8388608-{len(PAYLOAD)-1}")) == 2, requests
    print("PASS observed real HTTP Range requests:", requests)
finally:
    server.shutdown()
