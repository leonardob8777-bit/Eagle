#!/usr/bin/env python3
"""Exercise the real file-view Save handler across Prepare generations."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
view = (ROOT / app_source_path("views/fm/FileView.swift")).read_text()
save = declaration(view, "    private func save()").replace("private func", "func", 1)
write = "EagleFileContentServices.live.write("
assert save.count(write) == 1, "Save no longer has a single selected-engine write"
save = save.replace(write, "self.writeFile(", 1)

fixture = r'''
import Foundation

nonisolated struct ProbeEngine: EagleVFSReadAccess {
    func listDirectory(path: String) -> EagleVFSListResult { .failed(-1) }
    func readFile(path: String, maxSize: Int) -> Data? { nil }
    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? { nil }
    func fileSize(path: String) -> Int64 { -1 }
}

nonisolated final class NativeSession: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var preparing = false
    private var operations = 0
    private var begins = 0
    private var ends = 0

    func snapshot() -> EagleFileBrowserReadSnapshot {
        lock.lock()
        let epoch = generation
        lock.unlock()
        let reservation = EagleFileBrowserReadReservation(
            generation: epoch,
            begin: { [self] expected in
                lock.lock()
                defer { lock.unlock() }
                guard !preparing && generation == expected else { return false }
                operations += 1
                begins += 1
                return true
            },
            end: { [self] in
                lock.lock()
                defer { lock.unlock() }
                precondition(operations > 0)
                operations -= 1
                ends += 1
            }
        )
        return EagleFileBrowserReadSnapshot(
            engine: ProbeEngine(), isVFSReady: true, nativeReservation: reservation
        )
    }

    func finishPrepare() {
        lock.lock()
        precondition(operations == 0)
        generation += 1
        lock.unlock()
    }

    func setPreparing(_ value: Bool) {
        lock.lock()
        preparing = value
        lock.unlock()
    }

    var held: Bool {
        lock.lock()
        defer { lock.unlock() }
        return operations > 0
    }

    func counts() -> (Int, Int, Int) {
        lock.lock()
        defer { lock.unlock() }
        return (operations, begins, ends)
    }
}

struct EagleFileMessage {
    let title: String
    let text: String
}

@MainActor final class SaveHarness {
    let item = EagleFileItem(path: "/fixture/note.txt", isdir: false)
    let readsbx: Bool
    let writevfs: Bool
    let native: NativeSession
    var loadedSnapshot: EagleFileBrowserReadSnapshot?
    var editor = EagleFileEditor()
    var msg: EagleFileMessage?
    var loads = 0
    var writes = 0
    var unreservedWrites = 0
    var writeSucceeds = true

    init(readsbx: Bool, writevfs: Bool, native: NativeSession) {
        self.readsbx = readsbx
        self.writevfs = writevfs
        self.native = native
        editor.receive(text: "old", editable: true)
        precondition(editor.beginEditing())
        editor.text = "new"
    }

    func writeFile(path: String, data: Data, readsSandbox: Bool, writesVFS: Bool) -> Bool {
        precondition(path == item.path && readsSandbox == readsbx && writesVFS == writevfs)
        precondition(data == Data("new".utf8))
        writes += 1
        if writesVFS && !native.held { unreservedWrites += 1 }
        return writeSucceeds
    }

    func load() { loads += 1 }

/* SAVE METHOD */
}

@main struct Checks {
    @MainActor static func main() {
        let native = NativeSession()
        for (sandbox, vfs) in [(false, true), (true, true)] {
            let current = SaveHarness(readsbx: sandbox, writevfs: vfs, native: native)
            current.loadedSnapshot = native.snapshot()
            current.save()
            precondition(current.writes == 1 && current.unreservedWrites == 0)
            precondition(current.loads == 1 && current.msg?.title == "Saved")

            let capturedBeforePrepare = native.snapshot()
            native.finishPrepare()
            let lateCallback = SaveHarness(readsbx: sandbox, writevfs: vfs, native: native)
            lateCallback.loadedSnapshot = capturedBeforePrepare
            lateCallback.save()
            precondition(lateCallback.writes == 0 && lateCallback.unreservedWrites == 0)
            precondition(lateCallback.loads == 1 && lateCallback.msg?.text.contains("session") == true)

            let noNativeLease = SaveHarness(readsbx: sandbox, writevfs: vfs, native: native)
            noNativeLease.loadedSnapshot = EagleFileBrowserReadSnapshot(engine: ProbeEngine(), isVFSReady: true)
            noNativeLease.save()
            precondition(noNativeLease.writes == 0 && noNativeLease.loads == 1)

            let busy = SaveHarness(readsbx: sandbox, writevfs: vfs, native: native)
            busy.loadedSnapshot = native.snapshot()
            native.setPreparing(true)
            busy.save()
            native.setPreparing(false)
            precondition(busy.writes == 0 && busy.loads == 1)
        }

        let sandboxOnly = SaveHarness(readsbx: true, writevfs: false, native: native)
        sandboxOnly.loadedSnapshot = nil
        sandboxOnly.save()
        precondition(sandboxOnly.writes == 1 && sandboxOnly.unreservedWrites == 0)
        precondition(sandboxOnly.loads == 1 && sandboxOnly.msg?.title == "Saved")

        let failedWrite = SaveHarness(readsbx: false, writevfs: true, native: native)
        failedWrite.loadedSnapshot = native.snapshot()
        failedWrite.writeSucceeds = false
        failedWrite.save()
        precondition(failedWrite.writes == 1 && failedWrite.unreservedWrites == 0)
        precondition(failedWrite.loads == 0 && failedWrite.msg?.text == "VFS overwrite failed.")

        let counts = native.counts()
        precondition(counts.0 == 0 && counts.1 == counts.2)
        print("PASS: VFS and hybrid Save bind captured generation, reject late/busy/missing sessions, preserve sandbox Save and balance reservations")
    }
}
'''.replace("/* SAVE METHOD */", save)

with tempfile.TemporaryDirectory(prefix="eagle-fileview-save-generation-") as temporary:
    source = Path(temporary) / "Fixture.swift"
    source.write_text(fixture)
    binary = Path(temporary) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(source),
        str(ROOT / app_source_path("EagleCore/Access/EagleVFSReadAccess.swift")),
        str(ROOT / app_source_path("EagleServices/Files/EagleFileBrowserReadWorker.swift")),
        str(ROOT / app_source_path("EagleCore/Files/EagleFileBrowserReadReservation.swift")),
        str(ROOT / app_source_path("EagleCore/Files/EagleFileEditor.swift")),
        str(ROOT / app_source_path("EagleCore/Files/EagleFileItem.swift")),
        "-o", str(binary),
    ], cwd=ROOT, check=True, timeout=60)
    subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=20)
