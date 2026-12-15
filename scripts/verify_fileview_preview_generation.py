#!/usr/bin/env python3
"""Exercise FileView's real result-publication callback with stale media files."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
view = (ROOT / app_source_path("views/fm/FileView.swift")).read_text()
load = declaration(view, "    private func load()")
callback = declaration(load, "DispatchQueue.main.async {")
callback = callback[len("DispatchQueue.main.async {"):-1]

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
    private var active = 0

    func snapshot() -> EagleFileBrowserReadSnapshot {
        lock.lock()
        let captured = generation
        lock.unlock()
        return EagleFileBrowserReadSnapshot(
            engine: ProbeEngine(), isVFSReady: true,
            nativeReservation: EagleFileBrowserReadReservation(
                generation: captured,
                begin: { [self] expected in
                    lock.lock()
                    defer { lock.unlock() }
                    guard generation == expected else { return false }
                    active += 1
                    return true
                },
                end: { [self] in
                    lock.lock()
                    precondition(active > 0)
                    active -= 1
                    lock.unlock()
                }
            )
        )
    }

    func finishPrepare() {
        lock.lock()
        precondition(active == 0)
        generation += 1
        lock.unlock()
    }
}

enum EagleFilePreview {
    case loading
    case media(URL)
    case error(String)
}

struct EagleLoadedFile {
    let preview: EagleFilePreview
    let text: String
    let editable: Bool
}

@MainActor let resources = EagleFilePreviewResources()
@MainActor var request = UUID()
@MainActor var loaded = EagleLoadedFile(preview: .loading, text: "", editable: false)
@MainActor var outurl: URL?
@MainActor var readsbx = false
@MainActor var writevfs = true
@MainActor var snapshot = NativeSession().snapshot()
@MainActor var loadedSnapshot: EagleFileBrowserReadSnapshot?
@MainActor var preview: EagleFilePreview = .loading
@MainActor var editor = EagleFileEditor()
@MainActor var exporturl: URL?

@MainActor func publish() {
/* CALLBACK BODY */
}

@main struct Checks {
    @MainActor static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let native = NativeSession()
        let staleFile = directory.appendingPathComponent("stale.mp4")
        try Data("old media".utf8).write(to: staleFile)
        request = resources.begin()
        snapshot = native.snapshot()
        loaded = EagleLoadedFile(preview: .media(staleFile), text: "old", editable: true)
        outurl = staleFile
        editor.receive(text: "previous", editable: true)
        native.finishPrepare()
        publish()
        precondition(!FileManager.default.fileExists(atPath: staleFile.path))
        guard case .error(let message) = preview else { preconditionFailure("stale preview published") }
        precondition(message.contains("session") && loadedSnapshot == nil && exporturl == nil)
        precondition(!editor.isEditable)

        let currentFile = directory.appendingPathComponent("current.mp4")
        try Data("current media".utf8).write(to: currentFile)
        request = resources.begin()
        snapshot = native.snapshot()
        loaded = EagleLoadedFile(preview: .media(currentFile), text: "current", editable: false)
        outurl = currentFile
        publish()
        precondition(FileManager.default.fileExists(atPath: currentFile.path))
        guard case .media(let published) = preview else { preconditionFailure("current preview rejected") }
        precondition(published == currentFile && loadedSnapshot != nil && exporturl == currentFile)
        resources.close()
        precondition(!FileManager.default.fileExists(atPath: currentFile.path))
        print("PASS: stale callback discards preview and temporary media; current callback retains then cleans media")
    }
}
'''.replace("/* CALLBACK BODY */", callback)

with tempfile.TemporaryDirectory(prefix="eagle-fileview-preview-generation-") as temporary:
    work = Path(temporary)
    source = work / "Fixture.swift"
    source.write_text(fixture)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(source),
        str(ROOT / app_source_path("EagleCore/Access/EagleVFSReadAccess.swift")),
        str(ROOT / app_source_path("EagleServices/Files/EagleFileBrowserReadWorker.swift")),
        str(ROOT / app_source_path("EagleCore/Files/EagleFileBrowserReadReservation.swift")),
        str(ROOT / app_source_path("EagleAdapters/Files/EagleFilePreviewResources.swift")),
        str(ROOT / app_source_path("EagleCore/Files/EagleFileEditor.swift")),
        "-o", str(binary),
    ], cwd=ROOT, check=True, timeout=60)
    subprocess.run([str(binary), str(work)], cwd=ROOT, check=True, timeout=20)
