#!/usr/bin/env python3
"""Exercise production gallery preflight and ownership gates with fake sessions."""
from pathlib import Path
from eagle_project_paths import app_source_path
from dock_gallery_boundary_test_support import DOCK_EXECUTOR
from island_gallery_boundary_test_support import ISLAND_EXECUTOR
import argparse
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--baseline', type=Path)
args = parser.parse_args()
manager_source = (root / app_source_path('classes/EagleAccessManager.swift')).read_text()

def method(source, marker):
    start = source.index(marker)
    end = source.index('{', start) + 1
    depth = 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]

common = r'''
import Foundation
nonisolated final class RemoteCall: @unchecked Sendable {
    let isHealthy = true
    let lastCallTimedOut = false
    let lastError: String? = nil
    var destroyed = false
    var rawPID: Int32 = 42
    var isolated = true
    var reads = 0
    var pid: Int32 {
        precondition(!destroyed, "Read destroyed session before ownership")
        reads += 1; return rawPID
    }
    var creatingExtraThread: Bool {
        precondition(!destroyed, "Read destroyed session before ownership")
        reads += 1; return isolated
    }
}
final class UIApplication {
    static let shared = UIApplication()
    enum State { case active, background }
    var applicationState = State.active
}
nonisolated func find_process_pid(_ process: UnsafePointer<CChar>) -> Int32 { 42 }
final class Manager: EagleRemoteCallExclusiveHost {
    var fileopinprogress = false
    let remoteSessions = EagleRemoteCallSessionStore()
    var storedSBProc: RemoteCall? {
        get { remoteSessions.session }
        set { remoteSessions.replaceSession(newValue) }
    }
    var rcready = true
    var rcrunning = false
    var rcNativeCallInFlight: Bool { remoteSessions.nativeCallInFlight }
    var rcSafetyLocked = false
    var rcNativeCallLabel: String? { remoteSessions.nativeCallLabel }
    var rcLastError: String?
    var preparedBackendAvailable = true
    func requirePreparedRemoteCallBackend() -> Bool { preparedBackendAvailable }
    func logmsg(_ text: String) {}
'''
common += method(manager_source, 'private var remoteCallAdmission:') + '\n'
common += method(manager_source, 'func beginExclusiveRemoteCall(') + '\n'
if args.baseline:
    # The historical executors predate the explicit session argument. Adapt
    # their call signature in the harness so they can still exercise the
    # original session read that runs before admission.
    common += r'''
    func beginExclusiveRemoteCall(label: String) -> Bool {
        guard let session = storedSBProc else { return false }
        return beginExclusiveRemoteCall(label: label, expectedSession: session)
    }
'''
common += method(manager_source, 'func endExclusiveRemoteCall(') + '\n}\n'
common += r'''
struct Target { var displayName = "Island" }
enum Status { case failed }
final class Executor {
    let manager = Manager()
    static func readSpringBoardPID() -> Int32 { 42 }
    func springBoardPID() -> Int32 { 42 }
    func failure(en: String, es: String) -> Bool { false }
    func result(_ component: Int, _ status: Status, en: String, es: String) -> Bool { false }
    func log(_ stage: String, _ id: String, _ target: Target, _ detail: String) {}
    func run(_ candidate: RemoteCall?) -> Bool {
        let preparation: (RemoteCall?, String?) = (candidate, nil)
        let operationID = "qa"
        let target = Target()
        let component = 1
'''
tests = r'''
        precondition(manager.rcNativeCallInFlight, "Native dispatch lacks ownership")
        return true
    }
}
@main struct Tests {
    @MainActor static func main() async {
        let executor = Executor(); let manager = executor.manager
        let candidate = RemoteCall(); manager.storedSBProc = candidate
        let old = RemoteCall(); old.destroyed = true
        precondition(!executor.run(old) && old.reads == 0)
        precondition(!executor.run(nil) && !manager.rcNativeCallInFlight)
        manager.preparedBackendAvailable = false
        let unavailableReads = candidate.reads
        precondition(!executor.run(candidate) && candidate.reads == unavailableReads)
        manager.preparedBackendAvailable = true
        for _ in 0..<100 {
            precondition(executor.run(candidate))
            precondition(!manager.rcNativeCallInFlight && !manager.rcrunning)
        }
        candidate.rawPID = 43
        precondition(!executor.run(candidate) && !manager.rcNativeCallInFlight)
        precondition(!manager.rcready, "A rejected session must lose readiness")
        manager.rcready = true
        candidate.rawPID = 0
        precondition(!executor.run(candidate) && !manager.rcNativeCallInFlight)
        precondition(!manager.rcready)
        manager.rcready = true
        candidate.rawPID = 42; candidate.isolated = false
        precondition(!executor.run(candidate) && !manager.rcNativeCallInFlight)
        candidate.isolated = true
        precondition(manager.beginExclusiveRemoteCall(label: "owner", expectedSession: candidate))
        let before = candidate.reads
        precondition(!executor.run(candidate) && candidate.reads == before)
        precondition(manager.rcNativeCallLabel == "owner")
        manager.endExclusiveRemoteCall(label: "owner")
        for state in [UIApplication.State.background, .active] {
            UIApplication.shared.applicationState = state
            manager.fileopinprogress = state == .active
            precondition(!executor.run(candidate) && candidate.reads == before)
            manager.fileopinprogress = false
        }
        let cancelled = Task { @MainActor in executor.run(candidate) }
        cancelled.cancel()
        let accepted = await cancelled.value
        precondition(!accepted && candidate.reads == before && !manager.rcNativeCallInFlight)
        precondition(executor.run(candidate))
        precondition(!manager.rcNativeCallInFlight)
        print("PASS: stale, nil, PID mismatch, missing helper, rival, background, file operation, cancellation and 100 repeated operations")
    }
}
'''
files = [
    ('IslandGalleryView.swift', ISLAND_EXECUTOR),
    ('DockGalleryView.swift', DOCK_EXECUTOR),
]
if not args.baseline:
    for screen in ('IslandGalleryView.swift', 'IslandGalleryPresentation.swift', 'DockGalleryView.swift'):
        source = (root / app_source_path('views/new/' + screen)).read_text()
        assert not any(marker in source for marker in (
            'RemoteCall', 'eagle_set_aura_studio(',
        )), f'{screen} must leave native session admission and effect execution to its adapter'
        if 'find_process_pid(' in source:
            assert source.count('find_process_pid(') == 1 and \
                'EagleSpringBoardEffectIdentity.isCurrent(' in source, \
                f'{screen} may read SpringBoard PID only to verify its active badge'
with tempfile.TemporaryDirectory(prefix='eagle-gallery-lifetime-') as temp:
    for baseline_name, file in files:
        path = args.baseline / baseline_name if args.baseline else root / file
        source = path.read_text()
        start = source.index('        guard let process = preparation.0 else {')
        end = source.index('        let processBox =', start)
        guards = source[start:end]
        # Dock creates its ID in this block; other executors do so beforehand.
        prelude = common.replace('        let operationID = "qa"\n', '') if 'let operationID =' in guards else common
        for binding, line in [('target', '        let target = Target()\n'),
                              ('component', '        let component = 1\n')]:
            if not re.search(r'\b' + binding + r'\b', guards):
                prelude = prelude.replace(line, '')
        if not args.baseline:
            assert guards.index('beginExclusiveRemoteCall') < guards.index('process.pid')
            assert 'defer { manager.endExclusiveRemoteCall(label: label) }' in guards
            assert source.count('manager.endExclusiveRemoteCall(label: label)') == 1
        swift = Path(temp) / 'Test.swift'
        swift.write_text(prelude + guards + tests)
        binary = Path(temp) / 'test'
        access = root / app_source_path('EagleAdapters/Access')
        compiled = subprocess.run([
            'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor', '-warnings-as-errors', '-parse-as-library',
            str(root / app_source_path('EagleCore/Access/EagleRemoteCallAdmission.swift')),
            str(access / 'EagleRemoteCallSessionStore.swift'),
            str(access / 'EagleRemoteCallSessionValidator.swift'),
            str(access / 'EagleRemoteCallExclusiveCoordinator.swift'), str(swift), '-o', str(binary),
        ], capture_output=True, text=True, timeout=55)
        assert compiled.returncode == 0, compiled.stderr
        result = subprocess.run([str(binary)], capture_output=True, text=True)
        if args.baseline:
            assert result.returncode != 0 and 'Read destroyed session before ownership' in result.stderr
            print(f'REPRODUCED before fix: {baseline_name} reads the destroyed session')
        else:
            assert result.returncode == 0, result.stderr
            print(Path(file).name + ': ' + result.stdout.strip())
