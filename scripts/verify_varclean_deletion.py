#!/usr/bin/env python3
"""Verify VarClean deletion only inside temporary files and recording callbacks."""
from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
swift = r'''
import Foundation
@main struct Tests {
    nonisolated static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let parent = root.appendingPathComponent("parent", isDirectory: true)
        let child = parent.appendingPathComponent("child")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try Data([1, 2]).write(to: child)
        let untouched = root.appendingPathComponent("untouched")
        try Data([3, 4]).write(to: untouched)
        let missing = root.appendingPathComponent("missing")
        let dangling = root.appendingPathComponent("dangling")
        try FileManager.default.createSymbolicLink(atPath: dangling.path,
                                                    withDestinationPath: missing.path)
        let selected = [parent.path, missing.path, child.path, dangling.path, child.path]
        let result = EagleVarCleanDeletion.delete(
            selectedPaths: selected, allowedPaths: Set(selected)
        )
        precondition(result.deletedCount == 3 && result.failures.isEmpty,
                     "Count only files and dangling links actually removed, once each")
        precondition(!FileManager.default.fileExists(atPath: parent.path))
        precondition((try? FileManager.default.destinationOfSymbolicLink(atPath: dangling.path)) == nil)
        let untouchedBytes = try Data(contentsOf: untouched)
        precondition(untouchedBytes == Data([3, 4]))

        var probed: [String] = []
        var removed: [String] = []
        let denial = NSError(domain: "fixture", code: 41,
                             userInfo: [NSLocalizedDescriptionKey: "denied"])
        let names = ["/sandbox/a", "/sandbox/long/path", "/sandbox/not-there"]
        let recorded = EagleVarCleanDeletion.delete(
            selectedPaths: names, allowedPaths: Set(names), ancestorsSafe: { _ in true }, exists: { path in
            probed.append(path)
            return path != "/sandbox/not-there"
        }, remove: { path in
            removed.append(path)
            if path == "/sandbox/long/path" { throw denial }
        })
        precondition(Set(probed) == Set(names))
        precondition(Set(removed) == Set(["/sandbox/long/path", "/sandbox/a"]))
        precondition(recorded.deletedCount == 1 && recorded.failures == ["/sandbox/long/path: denied"])
        for protected in ["/var", "/var/Library", "/var/etc", "/var/usr",
                          "/private/var/Library", "/var/mobile", "/var/mobile/Library",
                          "/var/mobile/Library/Preferences", "/var/mobile/Media",
                          "/private/var/root/Library", "/var/mobile/../Library"] {
            precondition(!EagleVarCleanDeletion.mayRemoveSelectedPath(protected))
            let result = EagleVarCleanDeletion.delete(selectedPaths: [protected], allowedPaths: [protected],
                                                        ancestorsSafe: { _ in preconditionFailure("Protected ancestry checked") }, exists: { _ in
                preconditionFailure("Protected path probed")
            }, remove: { _ in preconditionFailure("Protected path removed") })
            precondition(result.deletedCount == 0 && result.failures.count == 1)
        }
        precondition(EagleVarCleanDeletion.mayRemoveSelectedPath("/var/mobile/Library/Caches/x"))
        precondition(EagleVarCleanDeletion.mayRemoveSelectedPath("/private/var/mobile/Library/Caches/x"))
        let notCatalogued = EagleVarCleanDeletion.delete(
            selectedPaths: ["/var/mobile/Library/Caches/not-catalogued"], allowedPaths: [],
            ancestorsSafe: { _ in preconditionFailure("Unlisted ancestry checked") },
            exists: { _ in preconditionFailure("Unlisted path probed") },
            remove: { _ in preconditionFailure("Unlisted path removed") }
        )
        precondition(notCatalogued.deletedCount == 0 && notCatalogued.failures.count == 1)
        let rulesData = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
        let rules = try JSONSerialization.jsonObject(with: rulesData) as! [String: [String: Any]]
        var usableLiterals = 0
        var protectedLiterals = 0
        for (base, rule) in rules {
            for item in rule["blacklist"] as? [Any] ?? [] {
                guard let name = item as? String else { continue }
                let path = (base as NSString).appendingPathComponent(name)
                if EagleVarCleanDeletion.mayRemoveSelectedPath(path) { usableLiterals += 1 }
                else { protectedLiterals += 1 }
            }
        }
        precondition(usableLiterals >= 90 && protectedLiterals >= 30,
                     "Specific VarClean rules remain available while direct var children are blocked")
        let actual = root.appendingPathComponent("actual", isDirectory: true)
        try FileManager.default.createDirectory(at: actual, withIntermediateDirectories: true)
        let protectedFile = actual.appendingPathComponent("keep")
        try Data([8]).write(to: protectedFile)
        let redirect = root.appendingPathComponent("redirect")
        try FileManager.default.createSymbolicLink(atPath: redirect.path, withDestinationPath: actual.path)
        let redirected = redirect.appendingPathComponent("keep")
        let redirectedResult = EagleVarCleanDeletion.delete(
            selectedPaths: [redirected.path], allowedPaths: [redirected.path],
            exists: { _ in preconditionFailure("Redirected path probed") },
            remove: { _ in preconditionFailure("Redirected path removed") }
        )
        precondition(redirectedResult.deletedCount == 0 && redirectedResult.failures.count == 1)
        let protectedBytes = try Data(contentsOf: protectedFile)
        precondition(protectedBytes == Data([8]))
        let empty = EagleVarCleanDeletion.delete(selectedPaths: [], exists: { _ in
            preconditionFailure("Empty list probed")
        }, remove: { _ in preconditionFailure("Empty list removed") })
        precondition(empty.deletedCount == 0 && empty.failures.isEmpty)
        print("PASS: catalog gate, protected var root, redirect rejection, dangling symlink, accurate count and unrelated files")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-varclean-deletion-') as directory:
    folder = Path(directory)
    source = folder / 'Tests.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleServices/Files/EagleVarCleanDiscovery.swift')),
        str(root / app_source_path('EagleServices/Files/EagleVarCleanDeletion.swift')),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder), str(root / app_source_path('other/VarCleanRules.json'))],
                   check=True, timeout=20)
