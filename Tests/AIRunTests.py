#!/usr/bin/env python3
"""Offline Swift 5 / macOS 13 AI suite. Only synthetic data, loopback sockets."""
import http.server
import json
from pathlib import Path
import subprocess
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parent.parent
SOURCES = sorted((ROOT / "JustSay/Core/AI").glob("*.swift"))
REQUESTS = []


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        REQUESTS.append((self.path, self.headers.get("Cookie"), self.headers.get("Authorization")))
        if self.path.startswith("/redirect/"):
            self.send_response(302)
            self.send_header("Location", f"http://localhost:{self.server.server_port}/leak")
            self.end_headers()
            return
        if self.path.startswith("/large/"):
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(9 * 1024 * 1024))
            self.end_headers()
            self.wfile.write(b"{")
            self.wfile.flush()
            time.sleep(0.5)  # Leave time for the client to reject the advertised size.
            return
        if self.path.startswith("/slow/"):
            time.sleep(1)
        body = json.dumps({"data": [{"id": "synthetic"}]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Set-Cookie", "must-not-return=1; Path=/")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass


def main():
    scratch = Path.home() / ".hermes/cache/scratch"
    scratch.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="justsay-ai-", dir=scratch) as folder:
        binaries = {}
        for name in ["AITests", "AIPolicyTests", "AIProviderTests", "AIHTTPTests"]:
            binary = str(Path(folder) / name)
            subprocess.run(["swiftc", "-swift-version", "5", "-warnings-as-errors", "-target", "arm64-apple-macosx13.0", "-parse-as-library", *map(str, SOURCES), str(ROOT / f"Tests/{name}.swift"), "-o", binary], check=True)
            binaries[name] = binary
            if name != "AIHTTPTests":
                subprocess.run([binary], check=True, timeout=30)
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        server.daemon_threads = True
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            subprocess.run([binaries["AIHTTPTests"], str(server.server_port)], check=True, timeout=30)
        finally:
            server.shutdown()
            server.server_close()
            thread.join()
        assert not any(path == "/leak" for path, _, _ in REQUESTS), "redirect leaked a request"
        assert all(cookie is None for _, cookie, _ in REQUESTS), "cookie replay detected"
        assert sum(path == "/v1/models" for path, _, _ in REQUESTS) == 2
        print("All four AI suites passed; loopback server verified no redirect follow or cookie replay.")


if __name__ == "__main__":
    main()
