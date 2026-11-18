#!/usr/bin/env python3
"""Check extracted VarClean discovery against disposable rule fixtures."""
from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source_path = root / app_source_path('EagleServices/Files/EagleVarCleanDiscovery.swift')
source = source_path.read_text()
assert 'VarCleanBridge' not in source
assert 'NSRegularExpression(pattern: pattern)' in source
assert 'seenpaths.insert(probepath)' in source
assert 'localizedCaseInsensitiveCompare' in source
print('PASS: Eagle service owns rule loading, path probing and prior matching policy', flush=True)

swift = r'''
import Foundation
@main struct Tests {
    nonisolated static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let fm = FileManager.default
        let fixtureBundle = root.appendingPathComponent("Rules.bundle", isDirectory: true)
        let resources = fixtureBundle.appendingPathComponent("Contents/Resources", isDirectory: true)
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        let rulesFile = resources.appendingPathComponent("VarCleanRules.json")
        try Data("{\"a\":{\"blacklist\":[\"x\"]}}".utf8).write(to: rulesFile)
        let bundle = Bundle(path: fixtureBundle.path)!
        precondition(EagleVarCleanRuleSource.loadRules(named: "Absent", in: bundle).isEmpty)
        let loaded = EagleVarCleanRuleSource.loadRules(named: "VarCleanRules", in: bundle)
        precondition((loaded["a"] as? [String: Any])?["blacklist"] as? [String] == ["x"])
        try Data("[]".utf8).write(to: rulesFile)
        precondition(EagleVarCleanRuleSource.loadRules(named: "VarCleanRules", in: bundle).isEmpty)
        try Data("{bad".utf8).write(to: rulesFile)
        precondition(EagleVarCleanRuleSource.loadRules(named: "VarCleanRules", in: bundle).isEmpty)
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
        precondition(EagleVarCleanDiscovery.loadGroups(rules: [:]).isEmpty)
        let rules: [String: Any] = [
            b.path: ["blacklist": ["link", "folder", "missing"]],
            a.path: ["blacklist": ["z.log", ["match": "regexp", "name": "^.*\\.log$"],
                                   "a.log", ["match": "regexp", "name": "[invalid"]]],
        ]
        var probes: [String] = []
        let groups = EagleVarCleanDiscovery.loadGroups(rules: rules, probe: { path in
            probes.append(path)
            return EagleVarCleanRuleSource.probePath(path)
        })
        precondition(groups.count == 2 && groups.map(\.path) == [a.path, b.path])
        precondition(groups[0].items.map(\.name) == ["a.log", "z.log"])
        precondition(groups[1].items.map(\.name) == ["folder", "link"])
        precondition(groups.allSatisfy { $0.items.allSatisfy { !$0.isselected && $0.id == $0.path } })
        precondition(groups[1].items[0].isdir && !groups[1].items[0].issymlink)
        precondition(groups[1].items[1].issymlink)
        precondition(probes.filter { $0 == a.appendingPathComponent("a.log").path }.count == 1)
        precondition(probes.contains(b.appendingPathComponent("missing").path))
        precondition(EagleVarCleanRuleSource.probePath("") == nil)
        precondition(EagleVarCleanRuleSource.probePath(b.appendingPathComponent("missing").path) == nil)
        let dangling = b.appendingPathComponent("dangling")
        try fm.createSymbolicLink(atPath: dangling.path, withDestinationPath: b.appendingPathComponent("absent").path)
        let danglingAttributes = EagleVarCleanRuleSource.probePath(dangling.path)
        precondition(danglingAttributes?.issymlink == true && danglingAttributes?.isdir == false)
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
        str(source_path),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
