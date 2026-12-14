#!/usr/bin/env python3
"""Check Wallet's local-first file boundary with disposable paths and fake VFS."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
current = (root / app_source_path("views/tweaks/CardView.swift")).read_text()
service = (root / app_source_path("EagleServices/Wallet/EagleWalletCardFileAccess.swift")).read_text()
assert "private var fileAccess: EagleWalletCardFileAccess { access.files }" in current
assert "fileAccess.readVFS(path: card.imgpath" in current
assert "fileAccess.readCompletePreferLocal(" in current
assert "fileAccess.writePreferLocal(" in current
assert all(name + ".shared" not in service for name in ("laramgr", "EagleAccessManager"))
assert "mgr.vfsread" not in current and "mgr.vfsoverwritewithdata" not in current
print("PASS: Wallet view uses the file boundary without direct VFS calls", flush=True)

swift = r'''
import Foundation
@MainActor final class EagleAccessManager {
    var vfsready = false
    var reads: [(String, Int)] = []
    var writes: [(String, Data)] = []
    var readResult: Data? = Data([8, 9])
    var writeResult = true
    func vfssize(path: String) -> Int64 { 2 }
    func vfsread(path: String, maxSize: Int) -> Data? {
        reads.append((path, maxSize))
        return readResult
    }
    func vfsoverwritewithdata(target: String, data: Data) -> Bool {
        writes.append((target, data))
        return writeResult
    }
}
func require(_ condition: Bool, _ message: String) { precondition(condition, message) }
@main struct Tests {
    @MainActor static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let local = root.appendingPathComponent("card.png")
        let missing = root.appendingPathComponent("missing.png")
        let denied = root.appendingPathComponent("absent-parent/card.png")
        let manager = EagleAccessManager()
        let unrelated = EagleAccessManager()
        let access = EagleWalletCardFileAccess.legacy(manager: manager)
        require(manager.reads.isEmpty && manager.writes.isEmpty, "Construction must not access files")
        require(access.readVFS(path: missing.path, maximumSize: 10) == nil && manager.reads.isEmpty,
                "Unavailable VFS read must not call native reader")
        let original = Data([1, 2, 3, 4])
        try original.write(to: local)
        require(access.readCompletePreferLocal(path: local.path, maximumSize: 4) == original,
                "Complete local read returns the exact bytes")
        require(access.readCompletePreferLocal(path: local.path, maximumSize: 2) == nil,
                "Complete local read must reject an oversized file")
        require(access.readPreferLocal(path: local.path, maximumSize: 2) == Data([1, 2]),
                "Local read keeps original maximum-size truncation")
        require(manager.reads.isEmpty, "Local success must not call VFS")
        require(access.readPreferLocal(path: missing.path, maximumSize: 10) == nil && manager.reads.isEmpty,
                "Missing local file with unavailable VFS")
        manager.vfsready = true
        require(access.readCompletePreferLocal(path: local.path, maximumSize: 2) == nil &&
                manager.reads.isEmpty,
                "Oversized local artwork must not retry through VFS")
        let link = root.appendingPathComponent("linked-card.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: local)
        require(access.readCompletePreferLocal(path: link.path, maximumSize: 10) == nil &&
                manager.reads.isEmpty,
                "A local artwork symlink must not be followed through either reader")
        require(access.readCompletePreferLocal(path: missing.path, maximumSize: 10) == Data([8, 9]),
                "Missing local artwork falls back to a complete VFS read")
        require(manager.reads.count == 1 && manager.reads[0].1 == 10,
                "Complete fallback forwards its maximum size")
        require(access.readPreferLocal(path: missing.path, maximumSize: 10) == Data([8, 9]),
                "Missing local file falls back to VFS")
        require(manager.reads.count == 2 && manager.reads[1].0 == missing.path && manager.reads[1].1 == 10,
                "VFS read path and limit forwarded")
        require(access.readVFS(path: local.path, maximumSize: 20) == Data([8, 9]) && manager.reads.count == 3,
                "Preview uses VFS-only read even when local file exists")
        let replacement = Data([5, 6])
        require(access.writePreferLocal(path: local.path, data: replacement), "Local atomic write succeeds")
        let localAfterWrite = try Data(contentsOf: local)
        require(localAfterWrite == replacement && manager.writes.isEmpty, "Local success does not call VFS")
        require(access.writePreferLocal(path: denied.path, data: replacement), "Failed local write falls back to VFS")
        require(manager.writes.count == 1 && manager.writes[0].0 == denied.path && manager.writes[0].1 == replacement,
                "VFS write path and bytes forwarded once")
        manager.writeResult = false
        require(!access.writePreferLocal(path: denied.path, data: replacement) && manager.writes.count == 2,
                "VFS failure forwarded without retry")
        manager.vfsready = false
        require(!access.writePreferLocal(path: denied.path, data: replacement) && manager.writes.count == 2,
                "Unavailable VFS does not receive failed local write")
        require(unrelated.reads.isEmpty && unrelated.writes.isEmpty, "Only supplied manager is used")
        require(!FileManager.default.fileExists(atPath: denied.path), "Fake fallback never writes denied fixture")
        print("PASS: local truncation, VFS preview/read/write fallback, failure forwarding and manager isolation")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-wallet-file-access-") as directory:
    folder = Path(directory)
    source = folder / "Tests.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(root / app_source_path("EagleServices/Wallet/EagleWalletCardFileAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
