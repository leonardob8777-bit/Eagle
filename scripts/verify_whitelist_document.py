#!/usr/bin/env python3
"""Exercise Whitelist's read-only document handling with temporary data."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
swift = r'''
import Foundation
@main struct Tests {
    nonisolated static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let targets = EagleWhitelistDocument.targets()
        precondition(targets.map(\.name) == ["Rejections.plist", "AuthListBannedUpps.plist", "AuthListBannedCdHashes.plist"])
        precondition(targets.map(\.path) == [
            "/private/var/db/MobileIdentityData/Rejections.plist",
            "/private/var/db/MobileIdentityData/AuthListBannedUpps.plist",
            "/private/var/db/MobileIdentityData/AuthListBannedCdHashes.plist",
        ])
        precondition(Set(targets.map(\.id)).count == 3)
        precondition(EagleWhitelistDocument.read(path: folder.appendingPathComponent("missing").path, maxSize: 10) == nil)
        let file = folder.appendingPathComponent("fixture")
        let bytes = Data((0..<40).map(UInt8.init))
        try bytes.write(to: file)
        precondition(EagleWhitelistDocument.read(path: file.path, maxSize: 100) == bytes)
        precondition(EagleWhitelistDocument.read(path: file.path, maxSize: 10) == bytes.prefix(10))
        precondition(EagleWhitelistDocument.read(path: file.path, maxSize: 40) == bytes)
        let original = try Data(contentsOf: file)
        precondition(original == bytes)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["Flag": true], format: .binary, options: 0)
        let xml = EagleWhitelistDocument.render(data: plist)
        precondition(xml.contains("<key>Flag</key>") && xml.contains("<true/>"))
        precondition(EagleWhitelistDocument.render(data: Data("plain text".utf8)) == "plain text")
        precondition(EagleWhitelistDocument.render(data: Data([0xff, 0x00, 0x80])) == "ff 00 80")
        let long = EagleWhitelistDocument.render(data: Data(repeating: 0xff, count: 4100))
        precondition(long.hasSuffix("... (4100 bytes total)"))
        precondition(long.split(separator: "\n")[0].split(separator: " ").count == 4096)
        print("PASS: ordered targets, absent/read cap, original bytes, plist/XML, UTF-8, binary hex and 4096-byte display cap")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-whitelist-document-') as directory:
    folder = Path(directory)
    source = folder / 'Tests.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleServices/Files/EagleWhitelistDocument.swift')),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
