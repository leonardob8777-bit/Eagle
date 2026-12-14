#!/usr/bin/env python3
"""Exercise the production font catalog transport against a slow local HTTP server."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import time

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
payload = bytes([65]) * (8 * 1024 * 1024)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    bytes_sent = {}
    completed = {path: threading.Event() for path in ("/announced", "/streamed")}
    state_lock = threading.Lock()

    def handle(self):
        try:
            super().handle()
        except ConnectionResetError:
            pass

    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path == "/small":
            body = b'{"fonts":[]}'
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/missing":
            self.send_error(404)
            return
        if self.path == "/empty":
            self.send_response(200)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.path not in ("/announced", "/streamed", "/cancelled"):
            self.send_error(404)
            return

        self.send_response(200)
        if self.path in ("/streamed", "/cancelled"):
            self.send_header("Transfer-Encoding", "chunked")
        else:
            self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        sent = 0
        try:
            for offset in range(0, len(payload), 16 * 1024):
                chunk = payload[offset:offset + 16 * 1024]
                if self.path in ("/streamed", "/cancelled"):
                    self.wfile.write(f"{len(chunk):X}\r\n".encode() + chunk + b"\r\n")
                else:
                    self.wfile.write(chunk)
                self.wfile.flush()
                sent += len(chunk)
                time.sleep(0.004)
            if self.path in ("/streamed", "/cancelled"):
                self.wfile.write(b"0\r\n\r\n")
        except (BrokenPipeError, ConnectionResetError, socket.timeout):
            pass
        finally:
            if self.path in self.completed:
                with self.state_lock:
                    self.bytes_sent[self.path] = sent
                self.completed[self.path].set()


server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
server.daemon_threads = True
thread = threading.Thread(target=server.serve_forever, daemon=True)
thread.start()
try:
    with tempfile.TemporaryDirectory(prefix="eagle-font-catalog-network-") as folder:
        binary = Path(folder) / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
            "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
            str(root / app_source_path("EagleCore/Fonts/EagleFontRepositorySettings.swift")),
            str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
            str(root / app_source_path("EagleAdapters/Fonts/EagleFontRepositoryTransport.swift")),
            str(root / app_source_path("EagleAdapters/Fonts/EagleBundledFontCatalog.swift")),
            str(root / "scripts/verify_font_catalog_bounded_network.swift"),
            "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary), str(server.server_port)], check=True, timeout=60)
        for path in ("/announced", "/streamed"):
            assert Handler.completed[path].wait(5), f"Server did not finish {path}"
            assert Handler.bytes_sent[path] < len(payload), (
                f"Oversized {path} catalog was fully transferred before cancellation"
            )
finally:
    server.shutdown()
    server.server_close()
