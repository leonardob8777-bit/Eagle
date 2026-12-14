#!/usr/bin/env python3
"""Check that cached extensionless animation keeps the HTTP image MIME type."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from base64 import b64decode
import subprocess
import tempfile
from threading import Thread

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
payload = b64decode("R0lGODdhAgACAIEAAP8AAAAAAAAAAAAAACwAAAAAAgACAAAIBgABCAQQEAA7")


class Handler(BaseHTTPRequestHandler):
    requests = 0

    def do_GET(self):
        type(self).requests += 1
        self.send_response(200)
        self.send_header("Content-Type", "image/gif")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(payload)

    def log_message(self, *_args):
        pass


fixture = r'''
import Foundation

@main enum MIMECacheCheck {
    @MainActor
    static func main() async throws {
        let url = URL(string: CommandLine.arguments[1])!
        let first = EagleRemoteMediaLoader()
        await first.load(url)
        guard case .loaded(_, let initialType, _) = first.state else {
            preconditionFailure("Extensionless GIF did not load")
        }
        precondition(initialType == "image/gif", "Initial HTTP MIME was lost")

        let second = EagleRemoteMediaLoader()
        await second.load(url)
        guard case .loaded(_, let cachedType, _) = second.state else {
            preconditionFailure("Cached GIF did not load")
        }
        precondition(cachedType == initialType,
                     "Cached extensionless GIF changed MIME and can lose animation")
        print("PASS: extensionless GIF keeps HTTP MIME after a gallery cache hit")
    }
}
'''


def main() -> None:
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    thread = Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        with tempfile.TemporaryDirectory(prefix="eagle-media-cache-mime-") as directory:
            work = Path(directory)
            swift_file = work / "Check.swift"
            swift_file.write_text(fixture)
            binary = work / "check"
            subprocess.run([
                "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
                "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
                str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
                str(root / app_source_path("EagleAdapters/EagleRemoteMediaLoader.swift")),
                str(swift_file), "-o", str(binary),
            ], check=True, timeout=90)
            url = f"http://127.0.0.1:{server.server_port}/preview"
            subprocess.run([str(binary), url], check=True, timeout=30)
            assert Handler.requests == 1, "Second view unexpectedly requested the image again"
    finally:
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    main()
