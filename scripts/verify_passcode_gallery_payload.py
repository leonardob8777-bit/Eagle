#!/usr/bin/env python3
"""Check passcode preview/package integrity rules without network or disk I/O."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
swift = r'''
import Foundation
import CryptoKit

@main struct Checks {
    nonisolated static func main() throws {
        let html = "<html>ok</html>"
        let data = Data(html.utf8)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        func previewRejected(_ bytes: Data, status: Int?, size: Int, sha: String) {
            do {
                _ = try EaglePasscodeGalleryPayload.previewHTML(bytes, statusCode: status,
                    expectedBytes: size, expectedSHA: sha)
                preconditionFailure("Bad preview accepted")
            } catch { precondition((error as NSError).code == CocoaError.fileReadCorruptFile.rawValue) }
        }
        func packageRejected(_ bytes: Data, size: Int, sha: String) {
            do {
                try EaglePasscodeGalleryPayload.validatePackage(bytes,
                    expectedBytes: size, expectedSHA: sha)
                preconditionFailure("Bad package accepted")
            } catch { precondition((error as NSError).code == CocoaError.fileReadCorruptFile.rawValue) }
        }
        let accepted = try EaglePasscodeGalleryPayload.previewHTML(data, statusCode: 200,
            expectedBytes: data.count, expectedSHA: digest.uppercased())
        precondition(accepted == html)
        previewRejected(data, status: 503, size: data.count, sha: digest)
        previewRejected(data, status: nil, size: data.count, sha: digest)
        previewRejected(data, status: 200, size: data.count + 1, sha: digest)
        previewRejected(data, status: 200, size: data.count, sha: String(repeating: "0", count: 64))
        let invalidUTF8 = Data([0xff, 0xfe])
        let invalidDigest = SHA256.hash(data: invalidUTF8).map { String(format: "%02x", $0) }.joined()
        previewRejected(invalidUTF8, status: 200, size: 2, sha: invalidDigest)
        try EaglePasscodeGalleryPayload.validatePackage(data,
            expectedBytes: data.count, expectedSHA: digest.uppercased())
        packageRejected(data, size: data.count + 1, sha: digest)
        packageRejected(data, size: data.count, sha: String(repeating: "0", count: 64))
        print("PASS: preview status, length, digest, UTF-8 and package length/digest validation")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-passcode-payload-") as directory:
    work = Path(directory)
    source = work / "Checks.swift"
    source.write_text(swift)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeGalleryPayload.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
