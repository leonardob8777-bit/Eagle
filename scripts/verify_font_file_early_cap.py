#!/usr/bin/env python3
"""Exercise the live font transport's download limit and temporary cleanup."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import time

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
payload = bytes([65]) * (2 * 1024 * 1024)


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
        if self.path == "/missing":
            self.send_error(404)
            return
        if self.path != "/oversized":
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Length", str(65 * 1024 * 1024))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        sent = 0
        try:
            for offset in range(0, len(payload), 16 * 1024):
                self.wfile.write(payload[offset:offset + 16 * 1024])
                self.wfile.flush()
                sent += 16 * 1024
                time.sleep(0.005)
        except (BrokenPipeError, ConnectionResetError, socket.timeout):
            pass
        finally:
            with self.lock:
                self.sent.append(sent)


fixture = r'''
import Darwin
import Foundation

@main enum FontFileCapCheck {
    @MainActor static func main() async throws {
        let base = URL(string: CommandLine.arguments[1])!
        let transport = EagleFontRepositoryTransport.makeLive()
        let prefix = "eagle-download-\(Darwin.getpid())-"
        func ownedFiles() throws -> [String] {
            try FileManager.default.contentsOfDirectory(
                atPath: FileManager.default.temporaryDirectory.path
            ).filter { $0.hasPrefix(prefix) }
        }
        let before = try ownedFiles()
        do {
            _ = try await transport.download(base.appendingPathComponent("oversized"))
            preconditionFailure("Oversized font download succeeded")
        } catch let error as URLError {
            precondition(error.code == .dataLengthExceedsMaximum, "Unexpected error: \(error)")
        }
        let afterOversized = try ownedFiles()
        precondition(afterOversized == before, "Oversized font left a temporary file")

        do {
            _ = try await transport.download(base.appendingPathComponent("missing"))
            preconditionFailure("HTTP 404 succeeded")
        } catch let error as URLError {
            precondition(error.code == .badServerResponse, "Unexpected HTTP error: \(error)")
        }
        let afterHTTPError = try ownedFiles()
        precondition(afterHTTPError == before, "HTTP error left a temporary file")

        do {
            _ = try await transport.download(URL(fileURLWithPath: "/tmp/not-a-font"))
            preconditionFailure("A local file URL was accepted")
        } catch let error as URLError {
            precondition(error.code == .unsupportedURL)
        }
        print("PASS: live font download stops oversized responses, rejects 404 and file URLs, and cleans temporaries")
    }
}
'''


def main() -> None:
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    server.daemon_threads = True
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        with tempfile.TemporaryDirectory(prefix="eagle-font-file-cap-") as folder:
            source = Path(folder) / "Check.swift"
            source.write_text(fixture)
            binary = Path(folder) / "check"
            subprocess.run([
                "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
                "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
                str(root / app_source_path("EagleCore/Fonts/EagleFontRepositorySettings.swift")),
                str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
                str(root / app_source_path("EagleAdapters/Fonts/EagleFontRepositoryTransport.swift")),
                str(root / app_source_path("EagleAdapters/Fonts/EagleBundledFontCatalog.swift")),
                str(source), "-o", str(binary),
            ], check=True, timeout=120)
            subprocess.run([
                str(binary), f"http://127.0.0.1:{server.server_port}/",
            ], check=True, timeout=35)
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline:
                with Handler.lock:
                    if Handler.sent:
                        break
                time.sleep(0.01)
            with Handler.lock:
                amounts = Handler.sent.copy()
            assert len(amounts) == 1, f"Expected one oversized request, got {amounts}"
            assert amounts[0] < len(payload), (
                f"Oversized font transferred all bytes before cancellation: {amounts}"
            )
            print(f"PASS: oversized font transfer stopped after {amounts[0]} of {len(payload)} offered bytes")
    finally:
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    main()
