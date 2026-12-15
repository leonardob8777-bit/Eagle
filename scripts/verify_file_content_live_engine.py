#!/usr/bin/env python3
"""Prove dormant file-content callbacks use the selected, ready VFS engine."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
service = (root / app_source_path("EagleServices/Files/EagleFileContentServices.swift")).read_text()
manager = (root / app_source_path("classes/EagleAccessManager.swift")).read_text()
assert "vfs_filesize(" not in service and "vfs_read(" not in service, \
    "File-content callback still bypasses the selected engine and native lease"
assert "EagleAccessManager.shared.vfssize(path: path)" in service
assert "EagleAccessManager.shared.vfsreadChunk(path: path, count: count, offset: offset)" in service
size_method = declaration(manager, "func vfssize(path:")
chunk_method = declaration(manager, "func vfsreadChunk(path:")

fixture = r'''
import Foundation

nonisolated struct EagleFileContentAccess {
    let readOutside: (String, Int) -> Data?
    let writeOutside: (String, Data) -> Bool
    let outsideFileSize: (String) -> Int64
    let readOutsideChunk: (String, Int, Int64) -> Data?
}

nonisolated final class ProbeEngine: EagleVFSReadAccess, @unchecked Sendable {
    private let lock = NSLock()
    let payload: Data
    let reportedSize: Int64
    private var chunks = 0
    private var sizes = 0

    init(_ payload: Data, size: Int64) {
        self.payload = payload
        self.reportedSize = size
    }
    func listDirectory(path: String) -> EagleVFSListResult { .failed(-1) }
    func readFile(path: String, maxSize: Int) -> Data? { nil }
    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? {
        lock.lock(); chunks += 1; lock.unlock()
        return payload
    }
    func fileSize(path: String) -> Int64 {
        lock.lock(); sizes += 1; lock.unlock()
        return reportedSize
    }
    func counts() -> (Int, Int) {
        lock.lock(); defer { lock.unlock() }
        return (chunks, sizes)
    }
}

@MainActor final class EagleAccessManager {
    static let shared = EagleAccessManager()
    var vfsready = false
    var prepareEngine: any EagleVFSReadAccess = ProbeEngine(Data(), size: -1)
/* MANAGER METHODS */
}

@MainActor struct EagleFileManagerAccess {
    static let live = Self()
    func read(at path: String, maximumSize: Int) -> Data? { Data([7]) }
    func overwrite(at path: String, data: Data) -> Bool { data == Data([8]) }
}

@main struct Checks {
    @MainActor static func main() {
        let manager = EagleAccessManager.shared
        let selected = ProbeEngine(Data([1, 2, 3]), size: 3)
        manager.prepareEngine = selected
        let access = EagleFileContentServices.live
        precondition(access.readOutside("/r", 1) == Data([7]))
        precondition(access.writeOutside("/w", Data([8])))
        precondition(access.outsideFileSize("/file") == -1)
        precondition(access.readOutsideChunk("/file", 3, 0) == nil)
        precondition(selected.counts() == (0, 0), "Not-ready callback entered native engine")

        manager.vfsready = true
        precondition(access.outsideFileSize("/file") == 3)
        precondition(access.readOutsideChunk("/file", 3, 0) == Data([1, 2, 3]))
        for (count, offset) in [(0, Int64(0)), (-1, Int64(0)),
                                (1024 * 1024 + 1, Int64(0)), (1, Int64(-1)),
                                (2, Int64.max)] {
            precondition(access.readOutsideChunk("/file", count, offset) == nil)
        }
        precondition(selected.counts() == (1, 1), "Invalid chunk reached native engine")

        let replacement = ProbeEngine(Data([4, 5]), size: 2)
        manager.prepareEngine = replacement
        precondition(access.outsideFileSize("/file") == 2)
        precondition(access.readOutsideChunk("/file", 2, 0) == Data([4, 5]))
        precondition(selected.counts() == (1, 1) && replacement.counts() == (1, 1),
                     "Callback retained a previous engine after selection changed")
        let oversizedResult = ProbeEngine(Data([9, 10, 11]), size: 3)
        manager.prepareEngine = oversizedResult
        precondition(access.readOutsideChunk("/file", 2, 0) == nil)
        let emptyResult = ProbeEngine(Data(), size: 0)
        manager.prepareEngine = emptyResult
        precondition(access.readOutsideChunk("/file", 2, 0) == nil)
        precondition(oversizedResult.counts() == (1, 0) && emptyResult.counts() == (1, 0),
                     "Invalid selected-engine results were accepted")
        print("PASS: file-content size/chunk fail closed and use current selected VFS engine")
    }
}
'''.replace("/* MANAGER METHODS */", size_method + "\n" + chunk_method)

with tempfile.TemporaryDirectory(prefix="eagle-file-content-live-engine-") as temporary:
    source = Path(temporary) / "Fixture.swift"
    source.write_text(fixture)
    binary = Path(temporary) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(source), str(root / app_source_path("EagleCore/Access/EagleVFSReadAccess.swift")),
        str(root / app_source_path("EagleServices/Files/EagleFileContentServices.swift")),
        "-o", str(binary),
    ], cwd=root, check=True, timeout=55)
    subprocess.run([str(binary)], cwd=root, check=True, timeout=20)
