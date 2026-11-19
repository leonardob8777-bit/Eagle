#!/usr/bin/env python3
"""Exercise Whitelist direct writes and VFS fallback on temporary paths only."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
swift = r'''
import Combine
import Foundation
@MainActor final class EagleAccessManager: ObservableObject {
    @Published var sbxready = false
    @Published var vfsready = false
    var writes: [(String, Data)] = []
    var result = false
    func vfsoverwritewithdata(target: String, data: Data) -> Bool {
        writes.append((target, data))
        return result
    }
}
@main struct Tests {
    @MainActor static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let manager = EagleAccessManager()
        let access = EagleWhitelistAccess.legacy(manager: manager)
        let path = folder.appendingPathComponent("target.plist")
        let original = Data([7, 8, 9, 10])
        try original.write(to: path)
        precondition(manager.writes.isEmpty)
        let direct = EagleWhitelistWriter.write(path: path.path, data: Data([1, 2]), access: access)
        precondition(direct == "ok (2 bytes)")
        let replaced = try Data(contentsOf: path)
        precondition(replaced == Data([1, 2]) && manager.writes.isEmpty)
        precondition(EagleWhitelistWriter.write(path: path.path, data: Data(), access: access) == "ok (0 bytes)")
        let emptied = try Data(contentsOf: path)
        precondition(emptied.isEmpty)

        let unavailable = folder.appendingPathComponent("missing-parent/target.plist").path
        let payload = Data([31, 32, 33])
        let noVFS = EagleWhitelistWriter.write(path: unavailable, data: payload, access: access)
        precondition(noVFS.hasPrefix("open failed: errno=") && noVFS.hasSuffix(" | vfs not ready"))
        precondition(manager.writes.isEmpty)
        manager.vfsready = true
        let denied = EagleWhitelistWriter.write(path: unavailable, data: payload, access: access)
        precondition(denied.hasPrefix("open failed: errno=") && denied.hasSuffix(" | vfs overwrite failed"))
        precondition(manager.writes.count == 1 && manager.writes[0].0 == unavailable && manager.writes[0].1 == payload)
        manager.result = true
        let fallback = EagleWhitelistWriter.write(path: unavailable, data: payload, access: access)
        precondition(fallback == "ok (vfs overwrite)")
        precondition(manager.writes.count == 2 && !FileManager.default.fileExists(atPath: unavailable))
        let end = try Data(contentsOf: path)
        precondition(end.isEmpty)
        print("PASS: direct truncation, empty write, open failure, VFS gating, failure/success results and exact fallback bytes")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-whitelist-writer-') as directory:
    folder = Path(directory)
    source = folder / 'Tests.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleServices/Files/EagleWhitelistDocument.swift')),
        str(root / app_source_path('EagleServices/Files/EagleWhitelistAccess.swift')),
        str(root / app_source_path('EagleServices/Files/EagleWhitelistWriter.swift')),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
