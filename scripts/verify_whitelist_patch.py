#!/usr/bin/env python3
"""Check Whitelist multi-target preparation using a recording writer only."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
swift = r'''
import Combine
import Foundation
@MainActor final class EagleAccessManager: ObservableObject {
    @Published var sbxready = false
    @Published var vfsready = false
    func vfsoverwritewithdata(target: String, data: Data) -> Bool { false }
}
@main struct Tests {
    @MainActor static func main() throws {
        let targets = EagleWhitelistDocument.targets()
        let expected = targets.map(\.path)
        var writes: [(String, Data)] = []
        let success = EagleWhitelistPatch.apply(targets: targets) { path, data in
            writes.append((path, data))
            return "ok (0 bytes)"
        }
        switch success {
        case .completed(let failures): precondition(failures.isEmpty)
        case .failedToBuildPlist: preconditionFailure("Empty plist creation failed")
        }
        precondition(writes.map(\.0) == expected && writes.count == 3)
        for (_, data) in writes {
            let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            precondition((plist as? [String: Any])?.isEmpty == true)
            precondition(String(data: data, encoding: .utf8)?.contains("<plist") == true)
            precondition(data == writes[0].1)
        }
        writes.removeAll()
        let mixed = EagleWhitelistPatch.apply(targets: targets, makeData: { Data([1]) }) { path, data in
            writes.append((path, data))
            switch writes.count {
            case 1: return "denied"
            case 2: return "okay (prefix accepted)"
            default: return "failed"
            }
        }
        switch mixed {
        case .completed(let failures):
            precondition(failures == ["Rejections.plist: denied", "AuthListBannedCdHashes.plist: failed"])
        case .failedToBuildPlist: preconditionFailure("Injected bytes were rejected")
        }
        precondition(writes.map(\.0) == expected && writes.allSatisfy { $0.1 == Data([1]) })
        writes.removeAll()
        let noData = EagleWhitelistPatch.apply(targets: targets, makeData: { nil }) { path, data in
            writes.append((path, data))
            return "ok"
        }
        if case .failedToBuildPlist = noData {} else { preconditionFailure("Missing plist accepted") }
        precondition(writes.isEmpty)
        print("PASS: exact ordered targets, one empty XML plist, continued failures, ok-prefix policy and no writes on build failure")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-whitelist-patch-') as directory:
    folder = Path(directory)
    source = folder / 'Tests.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleServices/Files/EagleWhitelistDocument.swift')),
        str(root / app_source_path('EagleServices/Files/EagleWhitelistAccess.swift')),
        str(root / app_source_path('EagleServices/Files/EagleWhitelistWriter.swift')),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
