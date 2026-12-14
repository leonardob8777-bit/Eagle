#!/usr/bin/env python3
"""Verify the production preview loader stops an announced oversized response."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import time

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
payload = bytes(2 * 1024 * 1024)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    sent = []
    lock = threading.Lock()

    def handle(self):
        try:
            super().handle()
        except ConnectionResetError:
            pass

    def log_message(self, *_args):
        pass

    def do_GET(self):
        if self.path != "/too-large":
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", "image/png")
        self.send_header("Content-Length", str(41 * 1024 * 1024))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        count = 0
        try:
            for offset in range(0, len(payload), 16 * 1024):
                self.wfile.write(payload[offset:offset + 16 * 1024])
                self.wfile.flush()
                count += 16 * 1024
                time.sleep(0.005)
        except (BrokenPipeError, ConnectionResetError, socket.timeout):
            pass
        finally:
            with self.lock:
                self.sent.append(count)


fixture = r'''
import Foundation

@main enum PreviewCapCheck {
    @MainActor static func main() async {
        let url = URL(string: CommandLine.arguments[1])!
        let loader = EagleRemoteMediaLoader()
        await loader.load(url)
        guard case .failed = loader.state else {
            preconditionFailure("Oversized preview was accepted")
        }
        print("PASS: production preview loader rejects announced 41 MiB image")
    }
}
'''


def main() -> None:
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    server.daemon_threads = True
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        with tempfile.TemporaryDirectory(prefix="eagle-preview-early-cap-") as folder:
            source = Path(folder) / "Check.swift"
            source.write_text(fixture)
            binary = Path(folder) / "check"
            subprocess.run([
                "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
                "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
                str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
                str(root / app_source_path("EagleAdapters/EagleRemoteMediaLoader.swift")),
                str(source), "-o", str(binary),
            ], check=True, timeout=90)
            subprocess.run([
                str(binary), f"http://127.0.0.1:{server.server_port}/too-large",
            ], check=True, timeout=30)
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline:
                with Handler.lock:
                    if len(Handler.sent) == 2:
                        break
                time.sleep(0.01)
            with Handler.lock:
                amounts = Handler.sent.copy()
            assert len(amounts) == 2, f"Expected the loader's two attempts, received {amounts}"
            assert all(amount < len(payload) for amount in amounts), (
                f"Oversized preview transferred all bytes before cancellation: {amounts}"
            )
            print(f"PASS: both retry attempts stopped early: {amounts} of {len(payload)} bytes")
    finally:
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    main()
