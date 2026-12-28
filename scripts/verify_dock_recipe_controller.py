#!/usr/bin/env python3
"""Run the real recipe controller with legacy and Lara admission on the host.

Native access and recipe mutation are simulated; this does not validate system
files or a visible Dock result on a device.
"""
from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("views/new/HideDockIslandView.swift")).read_text()
controller = source[source.index("private final class EagleDockRecipeWork"):
                    source.index("struct HideDockIslandView: View")].replace("@Published ", "")
admission = (root / app_source_path("EagleCore/DockGallery/EagleDockBackgroundAdmission.swift")).read_text()
routes = (root / app_source_path("EagleCore/Access/EagleAccessRoute.swift")).read_text()
stub = r'''
import Foundation
protocol ObservableObject {}
enum EagleLocalization { static func text(en: String, es: String) -> String { en } }
func devicemachine() -> String { "iPhone17,1" }
func eagleSystemBuild() -> String? { "22G100" }
struct ProcessInfo {
    static let processInfo = ProcessInfo()
    let operatingSystemVersion = OperatingSystemVersion(majorVersion: 18, minorVersion: 6, patchVersion: 2)
}
extension URL { static var documents: URL { URL(fileURLWithPath: "/unused") } }
struct BackgroundID: Equatable { let value: Int; static let invalid = BackgroundID(value: -1) }
final class UIApplication {
    static let shared = UIApplication()
    enum State { case active, background }
    var applicationState = State.active
    var assertions = 0
    func beginBackgroundTask(withName: String, expirationHandler: @escaping () -> Void) -> BackgroundID {
        assertions += 1; return BackgroundID(value: 1)
    }
    func endBackgroundTask(_ id: BackgroundID) { assertions -= 1 }
}
final class Logger { func log(_ value: String) {}; func flushToDisk() {} }
let globallogger = Logger()
enum EagleSupportReason { case ios16Experimental, ios260Through2601, ios26After2601, iphone16IOS185KernelStageLab }
struct EagleSupportAssessment {
    let allowsPrepare: Bool
    let reason: EagleSupportReason
}
enum SupportState {
    static var assessment = EagleSupportAssessment(allowsPrepare: true, reason: .ios260Through2601)
}
func eagleSupportAssessment() -> EagleSupportAssessment { SupportState.assessment }
enum NativeState {
    static var allowed = true
    static var depth = 0, begins = 0, ends = 0, denied = 0
}
func eagle_rc_lease_begin_operation() -> Bool {
    NativeState.begins += 1
    guard NativeState.allowed else { NativeState.denied += 1; return false }
    NativeState.depth += 1
    return true
}
func eagle_rc_lease_end_operation() {
    precondition(NativeState.depth > 0)
    NativeState.depth -= 1; NativeState.ends += 1
}
enum RouteState {
    static var route: EagleAccessRoute? = .init(engineID: "darksword", scope: .fullPrepare)
    static var registered = true
}
enum EagleAccessComposition {
    static func select(for context: EagleAccessContext) -> EagleAccessRoute? { RouteState.route }
}
enum EaglePrepareEngineRegistry {
    static func make(for route: EagleAccessRoute) -> String? {
        RouteState.registered && route.scope == .fullPrepare ? route.engineID : nil
    }
}
struct EagleDockRecipes {
    static let systemDirectory = URL(fileURLWithPath: "/unused")
    enum State { case original, hidden, mixed }
    static var diskState = State.original
    static var reads = 0
    let directory: URL, backupDirectory: URL, identity: String
    static func fail(_ message: String) -> NSError {
        NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    func state() throws -> State { Self.reads += 1; return Self.diskState }
    func setHidden(_ hidden: Bool, shouldContinue: () -> Bool, write: (String, Data) -> Bool) throws {
        precondition(NativeState.depth > 0)
        Self.reads += 1
        guard shouldContinue(), write("/test/dock", Data([1])) else {
            throw NSError(domain: "test", code: 1)
        }
        Self.diskState = hidden ? .hidden : .original
    }
}
final class EagleAccessManager: @unchecked Sendable {
    static let shared = EagleAccessManager()
    var dsready = true, hasOffsets = true, vfsready = true
    var sbxready = true
    var preparedEngineIdentifier: String? = "darksword"
    var fileopinprogress = false, dsrunning = false, rcrunning = false, vfsrunning = false, sbxrunning = false
    var initSucceeds = true, writeSucceeds = true
    var preparations = 0, writes = 0
    var onPrepare: (() -> Void)?
    func vfsinit(completion: (Bool) -> Void) {
        preparations += 1; onPrepare?(); vfsready = initSucceeds; completion(initSucceeds)
    }
    func vfsoverwritewithdata(target: String, data: Data) -> Bool {
        precondition(fileopinprogress && NativeState.depth > 0)
        guard eagle_rc_lease_begin_operation() else { return false }
        defer { eagle_rc_lease_end_operation() }
        precondition(NativeState.depth == 2)
        writes += 1; return writeSucceeds
    }
}
'''
tests = r'''
@main struct Check {
    @MainActor static func main() async {
        let mgr = EagleAccessManager.shared, app = UIApplication.shared
        let controller = EagleDockBackgroundController.shared
        let scenario = CommandLine.arguments[1]
        if scenario.hasPrefix("lara-") {
            SupportState.assessment = .init(allowsPrepare: false, reason: .ios26After2601)
            RouteState.route = .init(engineID: "lara", scope: .fullPrepare)
            mgr.preparedEngineIdentifier = "lara"
        }
        switch scenario {
        case "ios16": SupportState.assessment = .init(allowsPrepare: true, reason: .ios16Experimental)
        case "ios26": SupportState.assessment = .init(allowsPrepare: true, reason: .ios260Through2601)
        case "ios261": SupportState.assessment = .init(allowsPrepare: false, reason: .ios26After2601)
        case "kernel-only": SupportState.assessment = .init(allowsPrepare: true, reason: .iphone16IOS185KernelStageLab)
        case "fresh": mgr.vfsready = false
        case "init-failed": mgr.vfsready = false; mgr.initSucceeds = false
        case "write-failed": mgr.writeSucceeds = false
        case "background": app.applicationState = .background
        case "cancel-prepare":
            mgr.vfsready = false
            mgr.onPrepare = { app.applicationState = .background }
        case "busy": mgr.rcrunning = true
        case "native-busy", "lara-native-busy": NativeState.allowed = false
        case "lara-candidate": mgr.dsready = false; mgr.preparedEngineIdentifier = nil
        case "lara-profile": mgr.hasOffsets = false
        case "lara-vfs": mgr.vfsready = false
        case "lara-sandbox": mgr.sbxready = false
        case "lara-mismatch": mgr.preparedEngineIdentifier = "darksword"
        case "lara-route-mismatch":
            RouteState.route = .init(engineID: "darksword", scope: .fullPrepare)
            SupportState.assessment = .init(allowsPrepare: true, reason: .ios260Through2601)
        case "lara-kernel-only": RouteState.route = .init(engineID: "lara", scope: .kernelStageOnly)
        case "lara-unregistered": RouteState.registered = false
        case "lara-write-failed": mgr.writeSucceeds = false
        case "lara-background": app.applicationState = .background
        case "lara-busy": mgr.rcrunning = true
        default: break
        }
        let admitted = EagleDockRecipeAdmission.assess(manager: mgr)
        if scenario == "lara-candidate" {
            precondition(admitted.canOfferPrepare && !admitted.canStartOperation && !admitted.canWrite)
        }
        if ["lara-kernel-only", "lara-unregistered", "lara-route-mismatch"].contains(scenario) {
            precondition(!admitted.canOfferPrepare && !admitted.canStartOperation && !admitted.canWrite)
        }
        let result = await controller.setHidden(true)
        let success = ["fresh", "repeat", "ios16", "ios26", "lara-ready"].contains(scenario)
        precondition(result.succeeded == success && result.offersRespring == success)
        precondition(!mgr.fileopinprogress && app.assertions == 0)
        if success {
            precondition(controller.hidden && mgr.writes == 1)
            let restored = await controller.setHidden(false)
            precondition(restored.succeeded && !controller.hidden)
            precondition(mgr.preparations == (scenario == "fresh" ? 1 : 0))
        } else if !["write-failed", "lara-write-failed"].contains(scenario) { precondition(mgr.writes == 0) }
        if scenario.hasPrefix("lara-") { precondition(mgr.preparations == 0) }
        precondition(NativeState.depth == 0 && NativeState.begins == NativeState.ends + NativeState.denied)
        if ["native-busy", "lara-native-busy"].contains(scenario) {
            precondition(EagleDockRecipes.reads == 0 && mgr.writes == 0)
        }
        print("PASS: recipe controller \(scenario)")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-recipe-controller-") as tmp:
    tmp = Path(tmp)
    code = tmp / "check.swift"
    code.write_text(routes + admission + stub + controller + tests)
    binary = tmp / "check"
    subprocess.run(["swiftc", "-swift-version", "5", "-parse-as-library", str(code), "-o", str(binary)], check=True)
    for scenario in ["fresh", "repeat", "ios16", "ios26", "ios261", "kernel-only",
                     "init-failed", "write-failed", "background", "cancel-prepare", "busy", "native-busy",
                     "lara-ready", "lara-candidate", "lara-profile", "lara-vfs", "lara-sandbox",
                     "lara-mismatch", "lara-route-mismatch", "lara-kernel-only", "lara-unregistered",
                     "lara-write-failed", "lara-background", "lara-busy", "lara-native-busy"]:
        subprocess.run([str(binary), scenario], check=True)
