#!/usr/bin/env python3
"""Compare shared extraction to the pre-cut implementation on disposable files."""
from pathlib import Path
import io
import struct
import subprocess
import tempfile
import zipfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
reference = "be93cff"
icon_path = "lara/classes/tweaks/darkboard/IconThemeManager.swift"
screen_path = "lara/views/tweaks/passcode/PasscodeView.swift"


def previous(path):
    return subprocess.check_output(["git", "show", f"{reference}:{path}"], cwd=root, text=True)


before = previous(icon_path)
start = before.index("    func unzipFile(at source:")
end = before.index("    private func findNextZipHeader(", start)
method = before[start:end].strip()
legacy = method.replace("func unzipFile(at source: URL, to destination: URL)",
                        "static func extract(at source: URL, to destination: URL, log: (String) -> Void)")
legacy = legacy.replace("unzip_logmsg(", "log(").replace(
    "ZipArchive(data: try Data(contentsOf: source))",
    "ZipArchive(data: try Data(contentsOf: source), log: { _ in })")

# All screen behavior outside archive selection remains byte-for-byte identical.
screen = previous(screen_path).replace(
    "    @ObservedObject private var themeManager = IconThemeManager.shared\n", "")
screen = screen.replace("                try themeManager.unzipFile(at: zipPath, to: tempDir)", '''                try EagleThemeArchiveExtractor.extract(
                    at: zipPath,
                    to: tempDir,
                    archiveLog: EagleAppDiagnostics.log,
                    log: { EagleAppDiagnostics.log("(zip) " + $0) }
                )''')
assert screen == subprocess.check_output(
    ["git", "show", f"f042650:{screen_path}"], cwd=root, text=True
)
replacement = '''    func unzipFile(at source: URL, to destination: URL) throws {
        try EagleThemeArchiveExtractor.extract(
            at: source,
            to: destination,
            archiveLog: EagleAppDiagnostics.log,
            log: unzip_logmsg
        )
    }

'''
current_icon = (root / app_source_path("classes/tweaks/darkboard/IconThemeManager.swift")).read_text()
assert current_icon.count(replacement) == 1
assert current_icon.count("try EagleThemeArchiveExtractor.copyArchive(at: workingURL, to: archivePath)") == 1

runner = r'''
import Foundation

nonisolated func snapshot(_ root: URL) throws -> [String: Data] {
    var result: [String: Data] = [:]
    let entries = FileManager.default.enumerator(atPath: root.path)!
    for case let relative as String in entries {
        let url = root.appendingPathComponent(relative)
        if try !url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory! {
            result["/" + relative] = try Data(contentsOf: url)
        }
    }
    return result
}

@main struct Checks {
    nonisolated static func main() throws {
        let fm = FileManager.default
        for path in CommandLine.arguments.dropFirst() {
            let source = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            let base = source.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            defer { try? fm.removeItem(at: base) }
            var trees: [[String: Data]] = []
            var failures: [Bool] = []
            var messages: [[String]] = []
            for old in [true, false] {
                let destination = base.appendingPathComponent("output")
                var log: [String] = []
                var failed = false
                do {
                    if old {
                        try Legacy.extract(at: source, to: destination, log: { log.append($0) })
                    } else {
                        try EagleThemeArchiveExtractor.extract(at: source, to: destination,
                            archiveLog: { _ in }, log: { log.append($0) })
                    }
                } catch { failed = true }
                trees.append(try snapshot(destination))
                failures.append(failed)
                messages.append(log.sorted())
                try fm.removeItem(at: destination)
            }
            let corrupt = path.contains("crc-") || path.contains("write-")
            if corrupt {
                precondition(!failures[0] && failures[1], "Partial legacy import must now fail: " + path)
                precondition(trees[0]["/1.png"] == Data("good".utf8) ||
                             trees[0]["/1.png"] == Data("still imported".utf8))
                precondition(trees[1]["/1.png"] == nil, "Extractor continued after a failed entry")
            } else {
                precondition(trees[0] == trees[1] && failures[0] == failures[1], path)
                precondition(messages[0] == messages[1], "diagnostic parity: " + path)
            }
            precondition(failures[1] == (path.hasSuffix("malformed.passthm") || corrupt), path)
            if path.contains("valid-") {
                precondition(trees[1]["/digits/0.png"] == Data("zero".utf8))
                precondition(trees[1]["/digits/1.jpg"] == Data("one".utf8))
                precondition(trees[1]["/digits/2.jpeg"] == Data("two".utf8))
                precondition(trees[1].count == 4)
            }
            if path.contains("crc-") {
                precondition(trees[1]["/0.png"] == nil)
            }
            precondition(!fm.fileExists(atPath: base.appendingPathComponent("escape.png").path))
        }
        print("PASS: valid archive parity, metadata and traversal skips; CRC/write failures stop partial import")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-theme-archive-") as directory:
    work = Path(directory)
    source = work / "Checks.swift"
    source.write_text(runner + "\nnonisolated enum Legacy {\n" + legacy + "\n}\n")
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Archives/EagleZIPArchive.swift")),
        str(root / app_source_path("EagleCore/Archives/EagleThemeArchiveExtractor.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    cases = []

    def fixture(name, data):
        path = work / (name + ".passthm")
        path.write_bytes(data)
        cases.append(str(path))

    for compression in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w", compression=compression) as archive:
            for path, data in [
                ("digits/", b""), ("digits/0.png", b"zero"),
                ("digits/1.jpg", b"one"), ("digits\\2.jpeg", b"two"),
                ("empty", b""), ("__MACOSX/3.png", b"metadata"),
                ("digits/.DS_Store", b"metadata"), ("digits/._4.png", b"metadata"),
                ("../escape.png", b"escape"), ("..\\escape.png", b"escape"),
            ]:
                archive.writestr(path, data)
        fixture(f"valid-{compression}", buffer.getvalue())

    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as archive:
        archive.writestr("0.png", b"bad")
        archive.writestr("1.png", b"good")
    broken = bytearray(buffer.getvalue())
    central = broken.index(b"PK\x01\x02")
    struct.pack_into("<I", broken, central + 16, 0)
    fixture("crc-failure", broken)

    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as archive:
        archive.writestr("collision", b"file")
        archive.writestr("collision/0.png", b"cannot write")
        archive.writestr("1.png", b"still imported")
    fixture("write-failure", buffer.getvalue())
    fixture("malformed", b"not a ZIP")
    subprocess.run([str(binary), *cases], check=True, timeout=20)
print("PASS: passcode import and icon manager preserved outside verified archive and permission bindings")
