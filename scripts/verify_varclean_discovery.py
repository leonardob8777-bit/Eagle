#!/usr/bin/env python3
"""Check extracted VarClean discovery against disposable rule fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
previous = subprocess.check_output([
    'git', 'show', '1ee1434:lara/views/tweaks/VarCleanView.swift'
], cwd=root, text=True)
types = previous[previous.index('nonisolated private struct varcleanmatch:'):previous.index('struct VarCleanView: View {')]
functions = previous[previous.index('nonisolated private func loadvarcleangroups()'):]
expected = 'import Foundation\n\n// Extracted from the inherited VarClean screen; rule and probe semantics are preserved.\n'
expected += types.replace('nonisolated private struct varcleanmatch', 'nonisolated struct EagleVarCleanMatch').replace('nonisolated private struct varcleangroup', 'nonisolated struct EagleVarCleanGroup').replace('varcleanmatch', 'EagleVarCleanMatch').replace('varcleangroup', 'EagleVarCleanGroup')
expected += 'nonisolated enum EagleVarCleanDiscovery {\n'
body = functions.replace('nonisolated private func loadvarcleangroups()', 'static func loadGroups()').replace('nonisolated private func probepaths(', 'private static func probePaths(').replace('nonisolated private func direntries(', 'private static func directoryEntries(').replace('varcleanmatch', 'EagleVarCleanMatch').replace('varcleangroup', 'EagleVarCleanGroup').replace('probepaths(', 'probePaths(').replace('direntries(', 'directoryEntries(')
expected += ''.join(('    ' + line if line.strip() else line) for line in body.splitlines(keepends=True))
expected += '}\n'
assert expected == (root / 'lara/EagleServices/Files/EagleVarCleanDiscovery.swift').read_text(), 'Discovery algorithm changed during extraction'
print('PASS: extracted discovery matches pre-cut rules, probes and sorting', flush=True)

swift = r'''
import Foundation
nonisolated enum VarCleanBridge {
    nonisolated(unsafe) static var rules: Any?
    nonisolated(unsafe) static var probes: [String] = []
    static func loadRulesNamed(_ name: String, in bundle: Bundle, error: inout NSError?) -> Any? {
        precondition(name == "VarCleanRules")
        return rules
    }
    static func probePathExists(_ path: String, isDirectory: inout ObjCBool, isSymlink: inout ObjCBool) -> Bool {
        probes.append(path)
        var directory = ObjCBool(false)
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &directory)
        isDirectory = directory
        isSymlink = ObjCBool((try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil)
        return exists || isSymlink.boolValue
    }
}
@main struct Tests {
    nonisolated static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let fm = FileManager.default
        let a = root.appendingPathComponent("A", isDirectory: true)
        let b = root.appendingPathComponent("B", isDirectory: true)
        try fm.createDirectory(at: a, withIntermediateDirectories: true)
        try fm.createDirectory(at: b, withIntermediateDirectories: true)
        for name in ["z.log", "a.log", "skip.txt"] {
            try Data([1]).write(to: a.appendingPathComponent(name))
        }
        try fm.createDirectory(at: b.appendingPathComponent("folder"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: b.appendingPathComponent("link").path,
                                  withDestinationPath: a.appendingPathComponent("a.log").path)
        VarCleanBridge.rules = nil
        precondition(EagleVarCleanDiscovery.loadGroups().isEmpty)
        VarCleanBridge.rules = [
            b.path: ["blacklist": ["link", "folder", "missing"]],
            a.path: ["blacklist": ["z.log", ["match": "regexp", "name": "^.*\\.log$"],
                                   "a.log", ["match": "regexp", "name": "[invalid"]]],
        ]
        let groups = EagleVarCleanDiscovery.loadGroups()
        precondition(groups.count == 2 && groups.map(\.path) == [a.path, b.path])
        precondition(groups[0].items.map(\.name) == ["a.log", "z.log"])
        precondition(groups[1].items.map(\.name) == ["folder", "link"])
        precondition(groups.allSatisfy { $0.items.allSatisfy { !$0.isselected && $0.id == $0.path } })
        precondition(groups[1].items[0].isdir && !groups[1].items[0].issymlink)
        precondition(groups[1].items[1].issymlink)
        precondition(VarCleanBridge.probes.filter { $0 == a.appendingPathComponent("a.log").path }.count == 1)
        precondition(VarCleanBridge.probes.contains(b.appendingPathComponent("missing").path))
        let intact = try Data(contentsOf: a.appendingPathComponent("z.log"))
        precondition(intact == Data([1]))
        print("PASS: literal and regex rules, deduplication, ordering, missing paths, directories, links and no deletion")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-varclean-discovery-') as directory:
    folder = Path(directory)
    source = folder / 'Tests.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / 'lara/EagleServices/Files/EagleVarCleanDiscovery.swift'),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
