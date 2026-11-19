#!/usr/bin/env python3
"""Verify file-viewer composition without accessing the native engine."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from project_banner_test_support import project_previous_project_banner
from verify_eagle_core_module_build import declaration
from verify_file_permissions_bindings import verify_permissions_migration


def verify_content_migration(root):
    source_paths = {
        "helper": "views/fm/FileSystemHelpers.swift",
        "view": "views/fm/FileView.swift",
    }
    paths = {key: app_source_path(relative) for key, relative in source_paths.items()}
    previous = {
        key: subprocess.check_output(["git", "show", "c337fa9:lara/" + relative], cwd=root, text=True)
        for key, relative in source_paths.items()
    }
    helper = previous["helper"]
    removed = "\n\n" + declaration(helper, "enum santanderfs") + "\n"
    assert helper.count(removed) == 1
    assert verify_permissions_migration(root)["helper"] == helper.replace(removed, "\n", 1), \
        "Helper changed outside removal of file-content access"
    expected_view = previous["view"]
    for old, new, count in (
        ("santanderfs.loadfile(item: item, readsbx: readsbx)",
         "EagleFileContentServices.live.load(item: item, readsSandbox: readsbx)", 1),
        ("santanderfs.preparetemp(item: item, readsbx: readsbx, maxbytes: 128 * 1024 * 1024)",
         "EagleFileContentServices.live.prepareTemporary(item: item, readsSandbox: readsbx, maximumSize: 128 * 1024 * 1024)", 2),
        ("santanderfs.writefile(path: item.path, data: data, readsbx: readsbx, writevfs: writevfs)",
         "EagleFileContentServices.live.write(path: item.path, data: data, readsSandbox: readsbx, writesVFS: writevfs)", 1),
    ):
        assert expected_view.count(old) == count
        expected_view = expected_view.replace(old, new)
    assert project_previous_project_banner((root / paths["view"]).read_text()) == expected_view, \
        "Viewer concurrency, limits, state, messages or resource ownership changed"

    access = (root / app_source_path("EagleAdapters/Files/EagleFileContentAccess.swift")).read_text()
    assert [line for line in access.splitlines() if line.startswith("import ")] == ["import Foundation"]
    assert all(name not in access for name in ("santander", "laramgr", "EagleAccessManager", "vfs_", "RemoteCall", "DarkSword", "@unchecked", "@Sendable"))
    for marker, changes in (
        ("static func loadfile(", (
            ("static func loadfile(item: santanderitem, readsbx: Bool)", "func load(item: EagleFileItem, readsSandbox: Bool)"),
            ("readsSandbox: readsbx", "readsSandbox: readsSandbox"),
            ("readData: { readdata(path: $0, readsbx: readsbx, max: $1) }", "readData: { read(path: $0, readsSandbox: readsSandbox, maximumSize: $1) }"),
            ("prepareMedia: { preparetemp(item: $0, readsbx: readsbx, maxbytes: $1) }", "prepareMedia: { prepareTemporary(item: $0, readsSandbox: readsSandbox, maximumSize: $1) }"),
            ("if readsbx", "if readsSandbox"),
            ("vfs_filesize(path)", "outsideFileSize(path)"),
        )),
        ("static func writefile(", (
            ("static func writefile(path: String, data: Data, readsbx: Bool, writevfs: Bool)", "func write(path: String, data: Data, readsSandbox: Bool, writesVFS: Bool)"),
            ("if writevfs", "if writesVFS"),
            ("EagleFileManagerAccess.live.overwrite(at: path, data: data)", "writeOutside(path, data)"),
            ("guard readsbx", "guard readsSandbox"),
        )),
        ("static func readdata(", (
            ("static func readdata(path: String, readsbx: Bool, max: Int)", "func read(path: String, readsSandbox: Bool, maximumSize: Int)"),
            ("readsSandbox: readsbx", "readsSandbox: readsSandbox"),
            ("maximumSize: max,", "maximumSize: maximumSize,"),
            ("outsideRead: { EagleFileManagerAccess.live.read(at: $0, maximumSize: $1) }", "outsideRead: readOutside"),
        )),
        ("static func preparetemp(", (
            ("static func preparetemp(item: santanderitem, readsbx: Bool, maxbytes: Int64)", """func prepareTemporary(
        item: EagleFileItem,
        readsSandbox: Bool,
        maximumSize: Int64,
        temporaryDirectory: URL = URL(fileURLWithPath: NSTemporaryDirectory())
    )"""),
            ("readsSandbox: readsbx", "readsSandbox: readsSandbox"),
            ("maximumSize: maxbytes,", "maximumSize: maximumSize,\n            temporaryDirectory: temporaryDirectory,"),
            ("outsideFileSize: { vfs_filesize($0) }", "outsideFileSize: outsideFileSize"),
            (declaration(helper, "outsideRead: { path, count, offset in"), "outsideRead: readOutsideChunk"),
        )),
    ):
        method = declaration(helper, marker)
        for old, new in changes:
            assert method.count(old) == 1, old
            method = method.replace(old, new, 1)
        current_marker = {
            "static func loadfile(": "func load(", "static func writefile(": "func write(",
            "static func readdata(": "func read(", "static func preparetemp(": "func prepareTemporary(",
        }[marker]
        assert declaration(access, current_marker) == method, "File-content routing changed: " + marker

    service = (root / app_source_path("EagleServices/Files/EagleFileContentServices.swift")).read_text()
    expected_service = '''// File-content app bindings extracted from FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

/// App composition for the file viewer's existing access route.
@MainActor
enum EagleFileContentServices {
    static let live = EagleFileContentAccess(
        readOutside: { EagleFileManagerAccess.live.read(at: $0, maximumSize: $1) },
        writeOutside: { EagleFileManagerAccess.live.overwrite(at: $0, data: $1) },
        outsideFileSize: { vfs_filesize($0) },
        ''' + declaration(helper, "outsideRead: { path, count, offset in").replace("outsideRead:", "readOutsideChunk:", 1).replace("\n    ", "\n") + '''
    )
}
'''
    assert service == expected_service, "App engine calls, isolation or chunk validation changed"
    assert "santanderfs" not in verify_permissions_migration(root)["helper"]
    return previous


def main():
    root = Path(__file__).resolve().parents[1]
    verify_content_migration(root)
    # The composition is production Swift. Only its engine and value object
    # are replaced so callbacks can be observed without device access.
    fixture = r'''
import Foundation

nonisolated struct EagleFileContentAccess {
    let readOutside: (String, Int) -> Data?
    let writeOutside: (String, Data) -> Bool
    let outsideFileSize: (String) -> Int64
    let readOutsideChunk: (String, Int, Int64) -> Data?
}
@MainActor enum Calls {
    static var values: [String] = []
    static var count = 3
}
@MainActor struct EagleFileManagerAccess {
    static let live = Self()
    func read(at path: String, maximumSize: Int) -> Data? {
        Calls.values.append("read:\(path):\(maximumSize)")
        return Data([4, 5])
    }
    func overwrite(at path: String, data: Data) -> Bool {
        Calls.values.append("write:\(path):\(data.base64EncodedString())")
        return data == Data([7, 8])
    }
}
@MainActor func vfs_filesize(_ path: String) -> Int64 {
    Calls.values.append("size:" + path)
    return 42
}
@MainActor func vfs_read(_ path: String, _ bytes: inout [UInt8], _ count: Int, _ offset: off_t) -> Int {
    Calls.values.append("chunk:\(path):\(count):\(offset)")
    for index in bytes.indices { bytes[index] = UInt8(index + 1) }
    return Calls.count
}
@main struct Checks {
    @MainActor static func main() {
        let access = EagleFileContentServices.live
        precondition(access.readOutside("/read", 19) == Data([4, 5]))
        precondition(access.writeOutside("/write", Data([7, 8])))
        precondition(!access.writeOutside("/write", Data()))
        precondition(access.outsideFileSize("/size") == 42)
        precondition(access.readOutsideChunk("/chunks", 5, 17) == Data([1, 2, 3]))
        for count in [-1, 0, 6] {
            Calls.count = count
            precondition(access.readOutsideChunk("/chunks", 5, 17) == nil)
        }
        precondition(Calls.values == [
            "read:/read:19", "write:/write:Bwg=", "write:/write:", "size:/size",
        ] + Array(repeating: "chunk:/chunks:5:17", count: 4))
        print("PASS: viewer and helper migration, unchanged file-content routing and exact app callbacks; native access simulated")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-file-content-bindings-") as directory:
        work = Path(directory)
        source = work / "Fixture.swift"
        source.write_text(fixture)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(source), str(root / app_source_path("EagleServices/Files/EagleFileContentServices.swift")),
            "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary)], check=True, timeout=20)


if __name__ == "__main__":
    main()
