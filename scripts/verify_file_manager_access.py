#!/usr/bin/env python3
"""Check file-manager access forwarding without touching device files."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import require_no_manager_dependency
from verify_file_permissions_bindings import verify_permissions_migration

root = Path(__file__).resolve().parents[1]
for path in (
    app_source_path("views/fm/SantanderView.swift"),
    app_source_path("views/fm/DirectoryView.swift"),
):
    require_no_manager_dependency((root / path).read_text())
require_no_manager_dependency(verify_permissions_migration(root)["helper"])

swift = r'''
import Combine
import Foundation

final class EagleAccessManager: ObservableObject {
    static let shared = EagleAccessManager()
    @Published var sbxready = false
    @Published var vfsready = false
    var calls: [String] = []
    func vfslistdir(path: String) -> [(name: String, isDir: Bool)]? {
        calls.append("list:" + path)
        return [("digit.png", false), ("folder", true)]
    }
    func vfsread(path: String, maxSize: Int) -> Data? {
        calls.append("read:\(path):\(maxSize)")
        return Data("existing".utf8)
    }
    func vfsoverwritewithdata(target: String, data: Data) -> Bool {
        calls.append("data:\(target):\(data.count)")
        return data == Data("replacement".utf8)
    }
    func vfsoverwritefromlocalpath(target: String, source: String) -> Bool {
        calls.append("file:\(target):\(source)")
        return source == "/source"
    }
}

@main struct Checks {
    static func main() {
        let manager = EagleAccessManager()
        let access = EagleFileManagerAccess.legacy(manager: manager)
        precondition(access.objectWillChange === manager.objectWillChange)
        precondition(!access.isSandboxReady && !access.isVFSReady)
        manager.sbxready = true
        manager.vfsready = true
        precondition(access.isSandboxReady && access.isVFSReady)
        precondition(access.list(at: "/cache")?.map(\.name) == ["digit.png", "folder"])
        precondition(access.read(at: "/cache/digit.png", maximumSize: 1024) == Data("existing".utf8))
        precondition(access.overwrite(at: "/cache/digit.png", data: Data("replacement".utf8)))
        precondition(access.overwrite(at: "/cache/digit.png", from: "/source"))
        precondition(manager.calls == [
            "list:/cache", "read:/cache/digit.png:1024", "data:/cache/digit.png:11",
            "file:/cache/digit.png:/source",
        ])
        manager.vfsready = false
        precondition(!access.isVFSReady)
        precondition(EagleAccessManager.shared.calls.isEmpty)
        print("PASS: live readiness, observation and four exact VFS operations")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-fm-access-") as directory:
    folder = Path(directory)
    source = folder / "Checks.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/Files/EagleFileManagerAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
