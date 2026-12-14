#!/usr/bin/env python3
"""Exercise the real manual kernelcache import and rollback without XPF."""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/funcs/fetchkcache.swift"
LABORATORY = ROOT / "EagleSources/views/app/settings/LaboratoryToolsView.swift"


def main() -> None:
    source = SOURCE.read_text()
    helper = declaration(source, "nonisolated enum EagleKernelCachePublication")
    view = LABORATORY.read_text()
    assert "EagleKernelCachePublication.importFile(" in view
    assert "validatePublished: { dlkcache() }" in view
    assert "fm.copyItem(at: url, to: dest)" not in view
    assert "eagle_clear_cached_kernelcache_preferences()" in view
    assert "Clear kernelcache data before trying again" not in view
    assert "Borra los datos del kernelcache antes de reintentarlo" not in view
    assert "backupMayExist(at: kernelcacheDocPath)" in view

    fixture = r'''
import Darwin
import Foundation

/* ACTUAL_HELPER */

@main struct Checks {
    static let valid = Data([0x30, 0x84, 0, 0, 0, 4, 1, 2, 3, 4])
    static let old = Data([0x30, 0x84, 0, 0, 0, 4, 5, 6, 7, 8])

    static func bytes(_ url: URL) -> Data { try! Data(contentsOf: url) }

    static func hasEntry(_ url: URL) -> Bool {
        var info = stat()
        return url.path.withCString { Darwin.lstat($0, &info) } == 0
    }

    static func noStaging(_ directory: URL) throws {
        let entries = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        precondition(!entries.contains(where: { $0.contains(".eagle-staging-") }))
    }

    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let source = root.appendingPathComponent("source")
        let target = root.appendingPathComponent("kernelcache")
        let backup = URL(fileURLWithPath: EagleKernelCachePublication.backupPath(for: target.path))
        try valid.write(to: source)

        var validated = 0
        let first = EagleKernelCachePublication.importFile(from: source, to: target.path) {
            validated += 1
            return bytes(target) == valid
        }
        precondition(first == .applied && validated == 1)
        precondition(bytes(target) == valid && !hasEntry(backup))
        try noStaging(root)

        try old.write(to: target)
        let invalid = root.appendingPathComponent("invalid")
        try Data("NOT IMG4".utf8).write(to: invalid)
        validated = 0
        precondition(EagleKernelCachePublication.importFile(from: invalid, to: target.path) {
            validated += 1; return true
        } == .rejected)
        precondition(validated == 0 && bytes(target) == old && !hasEntry(backup))
        try noStaging(root)

        validated = 0
        precondition(EagleKernelCachePublication.importFile(from: source, to: target.path) {
            validated += 1; return false
        } == .rejected)
        precondition(validated == 1 && bytes(target) == old && !hasEntry(backup))
        try noStaging(root)

        try FileManager.default.removeItem(at: target)
        precondition(EagleKernelCachePublication.importFile(from: source, to: target.path) {
            false
        } == .rejected)
        precondition(!hasEntry(target) && !hasEntry(backup))
        try noStaging(root)

        try old.write(to: target)
        try valid.write(to: backup)
        precondition(EagleKernelCachePublication.importFile(from: source, to: target.path) {
            true
        } == .rejected)
        precondition(bytes(target) == old && bytes(backup) == valid)
        try noStaging(root)
        try FileManager.default.removeItem(at: target)
        precondition(EagleKernelCachePublication.importFile(from: source, to: target.path) {
            true
        } == .appliedWithBackup)
        precondition(bytes(target) == valid && bytes(backup) == valid,
                     "An existing recovery backup was silently deleted")
        try noStaging(root)

        try FileManager.default.removeItem(at: target)
        try FileManager.default.removeItem(at: backup)
        let victim = root.appendingPathComponent("victim")
        try old.write(to: victim)
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: victim)
        precondition(EagleKernelCachePublication.importFile(from: source, to: target.path) {
            false
        } == .rejected)
        precondition(bytes(target) == old && bytes(victim) == old && !hasEntry(backup),
                     "A failed import changed a symlink victim")
        try FileManager.default.removeItem(at: target)

        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        precondition(EagleKernelCachePublication.importFile(from: source, to: target.path) {
            true
        } == .rejected)
        precondition(hasEntry(target) && !hasEntry(backup))
        try FileManager.default.removeItem(at: target)

        let fifo = root.appendingPathComponent("fifo")
        precondition(fifo.path.withCString { mkfifo($0, 0o600) } == 0)
        precondition(EagleKernelCachePublication.importFile(from: fifo, to: target.path) {
            true
        } == .rejected)
        precondition(!hasEntry(target))

        let huge = root.appendingPathComponent("huge")
        let largeFD = huge.path.withCString { Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL, 0o600) }
        precondition(largeFD >= 0)
        precondition(Darwin.ftruncate(largeFD, 1_073_741_825) == 0)
        Darwin.close(largeFD)
        precondition(EagleKernelCachePublication.importFile(from: huge, to: target.path) {
            true
        } == .rejected)
        precondition(!hasEntry(target))

        precondition(EagleKernelCachePublication.importFile(from: source, to: target.path) {
            try! old.write(to: target, options: .atomic)
            return false
        } == .recoveryFailed)
        precondition(bytes(target) == old && !hasEntry(backup),
                     "Failed recovery replaced a concurrent file")
        try noStaging(root)

        // Validation may observe a different inode after publish. Keep the
        // parked original and report uncertain recovery, even if it says yes.
        let changedTarget = root.appendingPathComponent("changed-after-publish")
        let changedBackup = URL(fileURLWithPath:
            EagleKernelCachePublication.backupPath(for: changedTarget.path))
        let displaced = root.appendingPathComponent("changed-displaced")
        let substitute = Data([0x30, 0x84, 0, 0, 0, 4, 0xaa, 0xbb, 0xcc, 0xdd])
        try old.write(to: changedTarget)
        precondition(EagleKernelCachePublication.importFile(from: source, to: changedTarget.path) {
            try! FileManager.default.moveItem(at: changedTarget, to: displaced)
            try! substitute.write(to: changedTarget)
            return true
        } == .recoveryFailed)
        precondition(bytes(changedTarget) == substitute)
        precondition(bytes(changedBackup) == old)
        precondition(bytes(displaced) == valid)
        try noStaging(root)
        print("PASS: manual import limits source, rolls back, preserves collisions and reports changed published identity")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-kernelcache-import-") as directory:
        root = Path(directory)
        source_file = root / "Checks.swift"
        source_file.write_text(fixture.replace("/* ACTUAL_HELPER */", helper))
        binary = root / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(source_file), "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=60)
        subprocess.run([str(binary), str(root)], cwd=ROOT, check=True, timeout=30)


if __name__ == "__main__":
    main()
