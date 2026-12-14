#!/usr/bin/env python3
"""Exercise the live URLSession per-task limit against a slow local HTTP server."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import time

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
payload = bytes([7]) * (2 * 1024 * 1024)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    bytes_sent = {}
    completed = {path: threading.Event() for path in (
        "/announced", "/streamed", "/cancelled",
        "/file-announced", "/file-streamed", "/file-cancelled",
    )}
    state_lock = threading.Lock()

    def handle(self):
        try:
            super().handle()
        except ConnectionResetError:
            pass

    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path in ("/small", "/file-small"):
            self.send_response(200)
            self.send_header("Content-Length", "3")
            self.end_headers()
            self.wfile.write(bytes([1, 2, 3]))
            return
        if self.path not in self.completed:
            self.send_error(404)
            return
        self.send_response(200)
        if self.path in ("/announced", "/cancelled", "/file-announced", "/file-cancelled"):
            self.send_header("Content-Length", str(len(payload)))
        else:
            self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()
        sent = 0
        try:
            for offset in range(0, len(payload), 16 * 1024):
                chunk = payload[offset:offset + 16 * 1024]
                if self.path in ("/streamed", "/file-streamed"):
                    self.wfile.write(f"{len(chunk):X}\r\n".encode() + chunk + b"\r\n")
                else:
                    self.wfile.write(chunk)
                self.wfile.flush()
                sent += len(chunk)
                time.sleep(0.005)
            if self.path in ("/streamed", "/file-streamed"):
                self.wfile.write(b"0\r\n\r\n")
        except (BrokenPipeError, ConnectionResetError, socket.timeout):
            pass
        finally:
            with self.state_lock:
                self.bytes_sent[self.path] = sent
            self.completed[self.path].set()

    def do_POST(self):
        if self.path not in ("/post-small", "/file-post-small"):
            self.send_error(404)
            return
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if body != b'{"liked":true}':
            self.send_error(400)
            return
        self.send_response(200)
        self.send_header("Content-Length", "2")
        self.end_headers()
        self.wfile.write(b"{}")


server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
server.daemon_threads = True
thread = threading.Thread(target=server.serve_forever, daemon=True)
thread.start()
try:
    with tempfile.TemporaryDirectory(prefix="eagle-bounded-download-") as folder:
        binary = Path(folder) / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
            "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
            str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
            str(root / "scripts/verify_bounded_download_lifecycle.swift"),
            "-o", str(binary),
        ], check=True, timeout=60)
        subprocess.run([str(binary), str(server.server_port)], check=True, timeout=30)
        for path in Handler.completed:
            assert Handler.completed[path].wait(5), f"Server did not finish {path}"
            assert Handler.bytes_sent[path] < len(payload), (
                f"Oversized {path} response was fully transferred before cancellation"
            )
finally:
    server.shutdown()
    server.server_close()
