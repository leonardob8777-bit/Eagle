#!/usr/bin/env python3
"""Exercise the actual Hide Island control admission and explicit tap route."""
from pathlib import Path
import subprocess,tempfile
from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration

root=Path(__file__).resolve().parents[1]
view=(root/app_source_path('views/new/HideDockIslandView.swift')).read_text()
markers=[
    '    private var busy: Bool {', '    private var islandSupported: Bool {',
    '    private var canPrepare: Bool {', '    private var islandControlAvailable: Bool {',
    '    private var canToggleSystemIsland: Bool {', '    private var islandUnavailableMessage: String? {',
    '    private func requestSystemIslandSuppression(',
]
methods='\n'.join(declaration(view,m).replace('private var','var',1).replace('private func','func',1) for m in markers)
assert '@ObservedObject private var prepareAvailability = EaglePrepareAvailability.shared' in view
assert 'private var canPrepare: Bool { prepareAvailability.canRequestPrepare }' in view
assert view.count('requestSystemIslandSuppression(')==2
assert '.disabled(!canToggleSystemIsland)' in view
assert '.eaglePrepareSheet(isPresented: $showAccess)' in view
native=declaration(view,'    private func updateSystemIslandSuppression(')
assert native.index('islandSupported, UIApplication.shared.applicationState == .active')<native.index('setVerifiedIslandSuppression(')
assert native.index('guard mgr.sbxready else')<native.index('setVerifiedIslandSuppression(')
assert 'prepare()' not in methods and 'vfsinit' not in methods

swift=r'''
import Foundation
enum Phase { case active, inactive }
enum AppState { case active, inactive }
final class UIApplication { static let shared=UIApplication(); var applicationState=AppState.active }
enum EagleLocalization { static func text(en:String,es:String)->String { en } }
struct EagleDynamicIslandCompatibility {
    enum Availability { case supported, unsupported, unknown }
    static var current=EagleDynamicIslandCompatibility()
    var isSimulator=false
    var availability=Availability.supported
    var canAttemptLiveIslandAura=true
}
final class PrepareAvailability {
    var canRequestPrepare=true, isChecking=false, canRetryMetadata=false
}
final class Manager {
    var sbxready=false, dsrunning=false, rcrunning=false, vfsrunning=false, sbxrunning=false, fileopinprogress=false
}
enum EagleHiddenIsland { static var remembers=0; static func remember(){remembers+=1} }
final class Fixture {
    let mgr=Manager(), prepareAvailability=PrepareAvailability()
    var isUpdatingDockBackground=false, isUpdatingIslandSetting=false, isInspectingIslandCutouts=false
    var islandReadFailed=false, isReadingSystemIslandSetting=false
    var scenePhase=Phase.active
    var showAccess=false
    var writes:[Bool]=[]
    func updateSystemIslandSuppression(_ hidden:Bool){writes.append(hidden)}
    METHODS
}
@main struct Checks {
    static func fresh(route:Bool=true)->Fixture {
        UIApplication.shared.applicationState = .active
        EagleDynamicIslandCompatibility.current=EagleDynamicIslandCompatibility()
        EagleDynamicIslandCompatibility.current.canAttemptLiveIslandAura=route
        EagleHiddenIsland.remembers=0
        return Fixture()
    }
    static func main() {
        let legacy=fresh()
        precondition(legacy.canToggleSystemIsland && !legacy.showAccess && legacy.writes.isEmpty)
        legacy.requestSystemIslandSuppression(true)
        precondition(legacy.showAccess && legacy.writes.isEmpty && EagleHiddenIsland.remembers==0)
        let ready=fresh(); ready.mgr.sbxready=true
        ready.requestSystemIslandSuppression(false)
        precondition(!ready.showAccess && ready.writes == [false] && EagleHiddenIsland.remembers==1)
        print("PASS: legacy18 explicit toggle opens Prepare before readiness; ready toggle preserves requested OFF mutation")

        let cold=fresh(route:false); cold.prepareAvailability.isChecking=true
        precondition(cold.canToggleSystemIsland && cold.islandUnavailableMessage!.contains("Checking"))
        precondition(!cold.showAccess && cold.writes.isEmpty)
        cold.requestSystemIslandSuppression(true)
        precondition(cold.showAccess && cold.writes.isEmpty)
        let retry=fresh(route:false); retry.prepareAvailability.canRetryMetadata=true
        precondition(retry.canToggleSystemIsland && retry.islandUnavailableMessage!.contains("not verified"))
        retry.requestSystemIslandSuppression(true)
        precondition(retry.showAccess && retry.writes.isEmpty)
        let unknown=fresh(route:false); unknown.prepareAvailability.canRequestPrepare=false
        unknown.requestSystemIslandSuppression(true)
        precondition(!unknown.canToggleSystemIsland && !unknown.showAccess && unknown.writes.isEmpty)
        let warmed=fresh(route:false)
        EagleDynamicIslandCompatibility.current.canAttemptLiveIslandAura=true
        precondition(!warmed.showAccess && warmed.writes.isEmpty)
        warmed.mgr.sbxready=true; warmed.requestSystemIslandSuppression(true)
        precondition(warmed.writes == [true])
        print("PASS:27 cold/checking/retry use public observable Prepare admission; metadata change alone never opens sheet or mutates")

        let flags:[ReferenceWritableKeyPath<Manager,Bool>]=[\.dsrunning,\.rcrunning,\.vfsrunning,\.sbxrunning,\.fileopinprogress]
        for flag in flags {
            let busy=fresh(); busy.mgr[keyPath:flag]=true; busy.requestSystemIslandSuppression(true)
            precondition(!busy.showAccess && busy.writes.isEmpty)
        }
        let probe=fresh(); probe.isInspectingIslandCutouts=true; probe.requestSystemIslandSuppression(true)
        precondition(!probe.showAccess && probe.writes.isEmpty)
        let background=fresh(); background.scenePhase = .inactive; background.requestSystemIslandSuppression(true)
        precondition(!background.showAccess && background.writes.isEmpty)
        let appInactive=fresh(); UIApplication.shared.applicationState = .inactive; appInactive.requestSystemIslandSuppression(true)
        precondition(!appInactive.showAccess && appInactive.writes.isEmpty)
        let readFailed=fresh(); readFailed.islandReadFailed=true; readFailed.requestSystemIslandSuppression(true)
        precondition(!readFailed.showAccess && readFailed.writes.isEmpty)
        for availability in [EagleDynamicIslandCompatibility.Availability.unsupported,.unknown] {
            let hardware=fresh(); EagleDynamicIslandCompatibility.current.availability=availability
            hardware.requestSystemIslandSuppression(true)
            precondition(!hardware.canToggleSystemIsland && !hardware.showAccess && hardware.writes.isEmpty)
            if availability == .unknown { precondition(hardware.islandUnavailableMessage!.contains("not verified")) }
        }
        let simulator=fresh(); EagleDynamicIslandCompatibility.current.isSimulator=true
        simulator.requestSystemIslandSuppression(true)
        precondition(!simulator.showAccess && simulator.writes.isEmpty)
        print("PASS: busy/probe/background/read failure, absent/unknown hardware and simulator block toggles without automatic Prepare")
    }
}
'''.replace('METHODS',methods)
with tempfile.TemporaryDirectory(prefix='eagle-island-control-') as directory:
    folder=Path(directory); source=folder/'Checks.swift'; binary=folder/'verify'; source.write_text(swift)
    subprocess.run(['xcrun','swiftc','-swift-version','5','-default-isolation','MainActor','-strict-concurrency=complete','-warnings-as-errors','-parse-as-library',str(source),'-o',str(binary)],check=True)
    subprocess.run([str(binary)],check=True,timeout=20)
print('PASS: real binding→handler→sheet/native readiness routing; no automatic trigger or admission broadening')
