#!/usr/bin/env python3
"""Exercise bounded Custom Overwrite, readback and rollback without device writes."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/tweaks/CustomView.swift")).read_text()
host = (root / app_source_path("views/tweaks/TweaksView.swift")).read_text()
assert "access.writeVerified(target: targetPath, source: sourcePath)" in view
assert "sourceStore.beginWrite()" in view and "sourceStore.finishWrite()" in view
assert "DispatchQueue.global" not in view
assert 'CustomView(access: .legacy(manager: mgr))' in host

swift = r'''
import Combine
import Foundation

@MainActor final class EagleAccessManager: ObservableObject {
    @Published var vfsready = false
    var messages: [String] = []
    var writes: [(String, Data, String)] = []
    var targetData = Data([1, 2, 3, 4])
    var sizeOffset: Int64 = 0
    var partialNext = false
    var failNext = false
    var failOnWriteNumber: Int?
    func logmsg(_ message: String) { messages.append(message) }
    func vfssize(path: String) -> Int64 { Int64(targetData.count) + sizeOffset }
    func vfsread(path: String, maxSize: Int) -> Data? { targetData }
    func vfsoverwritefromlocalpath(target: String, source: String) -> Bool {
        let data = try! Data(contentsOf: URL(fileURLWithPath: source))
        writes.append((target, data, source))
        if failNext { failNext = false; return false }
        if failOnWriteNumber == writes.count { return false }
        if partialNext {
            partialNext = false
            targetData = Data(data.prefix(2))
        } else {
            targetData = data
        }
        return true
    }
}

@main struct Checks {
    @MainActor static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let source = folder.appendingPathComponent("source.bin")
        try Data([9, 8]).write(to: source)
        let target = folder.appendingPathComponent("target.bin")
        try Data([1]).write(to: target)
        let manager = EagleAccessManager()
        let other = EagleAccessManager()
        let access = EagleCustomOverwriteAccess.legacy(manager: manager)
        precondition(!access.isReady && manager.writes.isEmpty)
        precondition(access.objectWillChange === manager.objectWillChange)
        precondition(access.writeVerified(target: target.path, source: source.path) == .rejected("VFS is not ready."))
        manager.vfsready = true
        precondition(access.isReady)
        precondition(access.writeVerified(target: target.path, source: source.path) == .applied)
        precondition(manager.targetData == Data([9, 8, 0, 0]))
        precondition(manager.writes.count == 1 && manager.writes[0].1 == manager.targetData)
        precondition(access.writeVerified(target: target.path, source: source.path) == .alreadyDesired)
        precondition(manager.writes.count == 1, "Already desired must not write")

        try Data([7, 6]).write(to: source)
        manager.partialNext = true
        let beforePartial = manager.targetData
        precondition(access.writeVerified(target: target.path, source: source.path) == .recovered)
        precondition(manager.targetData == beforePartial && manager.writes.count == 3,
                     "Partial write must restore exact previous bytes")
        manager.partialNext = true
        // Inject rollback denial after the first partial write.
        manager.failOnWriteNumber = manager.writes.count + 2
        precondition(access.writeVerified(target: target.path, source: source.path) == .recoveryUnverified)
        precondition(manager.writes.count == 5 && manager.targetData != beforePartial)
        manager.targetData = beforePartial
        manager.failOnWriteNumber = nil

        let count = manager.writes.count
        manager.sizeOffset = 1
        if case .rejected = access.writeVerified(target: target.path, source: source.path) {} else {
            preconditionFailure("Accepted inconsistent target size")
        }
        manager.sizeOffset = 8 * 1024 * 1024
        if case .rejected = access.writeVerified(target: target.path, source: source.path) {} else {
            preconditionFailure("Accepted oversized target")
        }
        manager.sizeOffset = 0
        let oversizedSource = folder.appendingPathComponent("large.bin")
        try Data(repeating: 3, count: 5).write(to: oversizedSource)
        if case .rejected = access.writeVerified(target: target.path, source: oversizedSource.path) {} else {
            preconditionFailure("Accepted source larger than target")
        }
        let link = folder.appendingPathComponent("link.bin")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        if case .rejected = access.writeVerified(target: target.path, source: link.path) {} else {
            preconditionFailure("Accepted source symlink")
        }
        if case .rejected = access.writeVerified(target: link.path, source: source.path) {} else {
            preconditionFailure("Accepted target symlink")
        }
        precondition(manager.writes.count == count && other.writes.isEmpty)
        precondition(manager.writes.allSatisfy { !FileManager.default.fileExists(atPath: $0.2) },
                     "Unique temporary writers must clean their sources")
        access.record("verified")
        precondition(manager.messages == ["verified"])
        print("PASS: complete read, exact padding, readback, rollback, uncertain recovery, bounds and symlinks")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-custom-overwrite-access-") as directory:
    folder = Path(directory)
    source = folder / "Checks.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/Files/EagleVerifiedFileTransaction.swift")),
        str(root / app_source_path("EagleServices/Files/EagleCustomOverwriteFiles.swift")),
        str(root / app_source_path("EagleServices/Files/EagleCustomOverwriteAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
