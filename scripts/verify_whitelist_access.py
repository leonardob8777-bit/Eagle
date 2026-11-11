#!/usr/bin/env python3
"""Check Whitelist access extraction with recording callbacks only."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
reference = 'e4c3c91'
path = 'lara/views/tweaks/WhitelistView.swift'
before = subprocess.check_output(['git', 'show', f'{reference}:{path}'], cwd=root, text=True)
start = before.index('    private struct wlfile: Identifiable {')
end = before.index('    @State private var contents:', start)
before = before[:start] + '    private let files = EagleWhitelistDocument.targets()\n\n' + before[end:]
before = before.replace('sbxread(path: f.path, maxSize: 2 * 1024 * 1024)',
                        'EagleWhitelistDocument.read(path: f.path, maxSize: 2 * 1024 * 1024)')
before = before.replace('render(data: data)', 'EagleWhitelistDocument.render(data: data)')
start = before.index('    private func sbxread(path: String, maxSize: Int)')
end = before.index('    private func sbxwrite(path: String, data: Data)', start)
before = before[:start] + before[end:]
start = before.index('    private func render(data: Data)')
before = before[:start].rstrip() + '\n}\n'
assert before == (root / path).read_text(), 'Whitelist direct write, fallback, messages or UI changed'
path = 'lara/views/tweaks/TweaksView.swift'
before = subprocess.check_output(['git', 'show', f'{reference}:{path}'], cwd=root, text=True)
assert before == (root / path).read_text()
print('PASS: exact Whitelist screen/host parity outside access substitutions', flush=True)

swift = r'''
import Combine
import Foundation
@MainActor final class laramgr: ObservableObject {
    @Published var sbxready = false
    @Published var vfsready = false
    var writes: [(String, Data)] = []
    var result = false
    func vfsoverwritewithdata(target: String, data: Data) -> Bool {
        writes.append((target, data))
        return result
    }
}
@main struct Tests {
    @MainActor static func main() {
        let manager = laramgr()
        let other = laramgr()
        let access = EagleWhitelistAccess.legacy(manager: manager)
        precondition(!access.isSandboxReady && !access.isVFSReady && manager.writes.isEmpty)
        precondition(access.objectWillChange === manager.objectWillChange)
        manager.sbxready = true
        precondition(access.isSandboxReady && !access.isVFSReady)
        manager.vfsready = true
        precondition(access.isSandboxReady && access.isVFSReady)
        manager.sbxready = false
        precondition(!access.isSandboxReady && access.isVFSReady)
        let data = Data([1, 2, 3])
        precondition(!access.overwriteWithVFS(path: "/target", data: data))
        manager.result = true
        precondition(access.overwriteWithVFS(path: "/other", data: Data()))
        precondition(manager.writes.count == 2 && manager.writes[0].0 == "/target")
        precondition(manager.writes[0].1 == data && manager.writes[1].0 == "/other" && manager.writes[1].1.isEmpty)
        precondition(other.writes.isEmpty)
        print("PASS: live sandbox/VFS readiness, publisher, exact bytes, paths and result forwarding")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-whitelist-access-') as directory:
    folder = Path(directory)
    source = folder / 'Tests.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / 'lara/EagleServices/Files/EagleWhitelistAccess.swift'),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
