#!/usr/bin/env python3
"""Run the real DirectoryView paste/replace handlers with session-bound clipboard sources."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/fm/DirectoryView.swift")).read_text()
paste = declaration(view, "    private func paste(").replace("private func", "func", 1)
replace = declaration(view, "    private func replace(").replace("private func", "func", 1)

fixture = r'''
import Combine
import Foundation

nonisolated struct EagleFileClipboardItem {
    let path: String
    let isdir: Bool
    let name: String
}
nonisolated struct EagleFileItem: Equatable {
    let path: String
    let isdir: Bool
    var name: String { (path as NSString).lastPathComponent }
}
typealias santanderitem = EagleFileItem
struct EagleFileMessage {
    let title: String
    let text: String
}
struct EagleDirectoryNativeRow {
    let item: EagleFileItem
    let reservation: EagleFileBrowserReadReservation
}

nonisolated final class NativeLeaseProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 1
    private var preparing = false
    private var active = 0
    private var begins = 0
    func reservation() -> EagleFileBrowserReadReservation {
        lock.lock()
        let captured = generation
        lock.unlock()
        return EagleFileBrowserReadReservation(
            generation: captured,
            begin: { [self] expected in
                lock.lock()
                defer { lock.unlock() }
                begins += 1
                guard !preparing, expected == generation else { return false }
                active += 1
                return true
            },
            end: { [self] in
                lock.lock()
                defer { lock.unlock() }
                precondition(active > 0)
                active -= 1
            }
        )
    }
    func completePrepare() {
        lock.lock()
        precondition(active == 0)
        generation += 1
        lock.unlock()
    }
    func setPreparing(_ value: Bool) {
        lock.lock()
        preparing = value
        lock.unlock()
    }
    func activeCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return active
    }
    func beginCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return begins
    }
}

@MainActor enum Trace {
    static var native = NativeLeaseProbe()
    static var plans = 0
    static var copies = 0
    static var writes = 0
    static var copyActive: [Int] = []
    static var writeActive: [Int] = []
    static func reset() {
        plans = 0; copies = 0; writes = 0
        copyActive = []; writeActive = []
    }
}
nonisolated enum EagleFilePaths {
    static func pastePath(item: EagleFileClipboardItem, in directory: String, replacing: Bool) throws -> String {
        MainActor.assumeIsolated { Trace.plans += 1 }
        return directory + "/" + item.name
    }
    static func replacementPath(item: EagleFileClipboardItem, at destination: String) throws -> String {
        MainActor.assumeIsolated { Trace.plans += 1 }
        return destination
    }
}
nonisolated enum EagleLocalFileAttributes {
    static func clearImmutableIfPossible(atPath path: String) { }
}
nonisolated enum EagleLocalFileCopy {
    static func copy(from source: URL, to destination: URL, replacing: Bool = false,
                     prepareDestination: (URL) -> Void) throws {
        MainActor.assumeIsolated {
            Trace.copies += 1
            Trace.copyActive.append(Trace.native.activeCount())
        }
        prepareDestination(destination)
    }
}
@MainActor final class FakeModel {
    var loads = 0
    func load(query: String) { loads += 1 }
    func withDisplayedVFSWrite(for row: EagleDirectoryNativeRow, operation: () -> Bool) -> Bool {
        guard row.reservation.begin(row.reservation.generation) else { return false }
        defer { row.reservation.end() }
        return operation()
    }
}
@MainActor final class EagleFileManagerAccess {
    static let live = EagleFileManagerAccess()
    func overwrite(at path: String, from source: String) -> Bool {
        Trace.writes += 1
        Trace.writeActive.append(Trace.native.activeCount())
        return true
    }
}
@MainActor final class Harness {
    let item = EagleFileItem(path: "/destination", isdir: true)
    let clip = EagleFileClipboard()
    let model = FakeModel()
    var readsbx: Bool
    var writevfs: Bool
    var query = ""
    var msg: EagleFileMessage?
    init(readsbx: Bool, writevfs: Bool) {
        self.readsbx = readsbx; self.writevfs = writevfs
    }
/* ACTIONS */
}

@main struct Checks {
    @MainActor static func main() {
        let native = Trace.native
        let source = EagleFileClipboardItem(path: "/source", isdir: false, name: "source")
        let target = EagleFileItem(path: "/destination/target", isdir: false)
        let local = Harness(readsbx: true, writevfs: false)
        local.clip.set(item: source, source: .vfs(reservation: native.reservation()))
        native.completePrepare()
        local.paste(replace: false)
        precondition(Trace.plans == 0 && Trace.copies == 0 &&
                     local.msg?.text.contains("Copy the file again") == true,
                     "Stale VFS source reached SBX Paste planning or mutation")
        local.replace(target, nativeRow: nil)
        precondition(Trace.plans == 0 && Trace.copies == 0 &&
                     local.msg?.text.contains("Copy the file again") == true,
                     "Stale VFS source reached SBX Replace planning or mutation")

        local.clip.set(item: source, source: .vfs(reservation: native.reservation()))
        local.paste(replace: false)
        local.replace(target, nativeRow: nil)
        precondition(Trace.plans == 2 && Trace.copies == 2 && Trace.copyActive == [1, 1],
                     "Current VFS source was not held through SBX Paste and Replace")
        precondition(native.activeCount() == 0)

        let beforeSandbox = native.beginCount()
        local.clip.set(item: source, source: .sandbox)
        native.setPreparing(true)
        local.paste(replace: false)
        native.setPreparing(false)
        precondition(Trace.copies == 3 && Trace.copyActive.last == 0 &&
                     native.beginCount() == beforeSandbox,
                     "Local source was blocked by native Prepare")

        let vfs = Harness(readsbx: false, writevfs: true)
        vfs.clip.set(item: source, source: .vfs(reservation: native.reservation()))
        vfs.replace(target, nativeRow: EagleDirectoryNativeRow(item: target, reservation: native.reservation()))
        precondition(Trace.writes == 1 && Trace.writeActive == [2] && native.activeCount() == 0)
        native.completePrepare()
        vfs.replace(target, nativeRow: EagleDirectoryNativeRow(item: target, reservation: native.reservation()))
        precondition(Trace.writes == 1 && vfs.msg?.text.contains("Copy the file again") == true,
                     "Old VFS source wrote under a fresh VFS destination")
        print("PASS: stale VFS clipboard source blocks SBX Paste/Replace and VFS Replace; current and local sources retain behavior")
    }
}
'''.replace("/* ACTIONS */", paste + "\n\n" + replace)

with tempfile.TemporaryDirectory(prefix="eagle-clipboard-actions-") as temporary:
    source = Path(temporary) / "Fixture.swift"
    source.write_text(fixture)
    binary = Path(temporary) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(source),
        str(root / app_source_path("EagleAdapters/Files/EagleFileClipboard.swift")),
        str(root / app_source_path("EagleServices/Files/EagleFileBrowserReadWorker.swift")),
        str(root / app_source_path("EagleCore/Files/EagleFileBrowserReadReservation.swift")),
        str(root / app_source_path("EagleCore/Access/EagleVFSReadAccess.swift")),
        "-o", str(binary),
    ], cwd=root, check=True, timeout=70)
    subprocess.run([str(binary)], cwd=root, check=True, timeout=20)
