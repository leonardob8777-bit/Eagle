#!/usr/bin/env python3
"""Run the production Prepare orchestration with a suspended fake old session."""
from pathlib import Path
from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("classes/EagleAccessManager.swift")).read_text()
cache_gate = declaration(
    (root / app_source_path("funcs/fetchkcache.swift")).read_text(),
    "nonisolated enum EagleKernelCacheOperation",
)

def block(marker):
    start = source.index(marker)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]

swift = r'''
import Foundation
func offsets_init() { Events.shared.append("offsets.init") }
final class Events {
    static let shared = Events()
    private let lock = NSLock()
    private var values: [String] = []
    func append(_ event: String) { lock.lock(); defer { lock.unlock() }; values.append(event) }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return values }
}
var journalAvailable = true
enum EaglePrepareAttemptJournal {
    enum Stage: String { case armed, darkSwordRunning, darkSwordReady, sandboxOpening }
    static func beginLatest(route: String, machine: String, systemBuild: String) -> String? {
        Events.shared.append("journal-begin:\(route):\(machine):\(systemBuild)")
        guard journalAvailable else { return nil }
        Events.shared.append("armed"); return "attempt"
    }
    static func mark(_ id: String?, stage: Stage, detail: String? = nil) {
        if let id { Events.shared.append("journal-owner:\(id)"); Events.shared.append(stage.rawValue) }
    }
    static func finish(_ id: String?, succeeded: Bool, detail: String? = nil) {
        if let id { Events.shared.append("journal-owner:\(id)"); Events.shared.append(succeeded ? "completed" : "failed") }
    }
}
struct Support { var allowsPrepare = true; var reason = Reason(); struct Reason { let rawValue = "supported" } }
enum Route: String { case stableLegacy, a18KernelStageLab }
var executionRoute = Route.stableLegacy
var systemBuildInput: String? = "22F76"
var observedBuild: String?
var routeAvailable = true
func eagleSupportAssessment(version: OperatingSystemVersion, machine: String, systemBuild: String?) -> Support { Support() }
func eagleSystemBuild() -> String? { systemBuildInput }
func devicemachine() -> String { "iPhone17,3" }
func eaglePrepareExecutionRoute(version: OperatingSystemVersion, machine: String, systemBuild: String?) -> Route { executionRoute }
struct EagleAccessContext {
    let version: OperatingSystemVersion
    let machine: String
    let systemBuild: String?
}
enum EagleAccessScope { case fullPrepare, kernelStageOnly }
struct EagleAccessRoute { let engineID: String; let scope: EagleAccessScope }
enum EagleLegacyDarkSwordRoute { static let engineID = "darksword" }
enum EagleLaraKernelRoute { static let engineID = "lara" }
// This fixture exercises the unchanged DarkSword cleanup scenarios only.
// Lara's selected-engine flow is covered by verify_prepare_view_provider_admission.
typealias EagleLaraPrepareEngine = EagleDarkSwordPrepareEngine
var selectedEngineID = EagleLegacyDarkSwordRoute.engineID
var selectedScope = EagleAccessScope.fullPrepare
enum EagleAccessComposition {
    static func select(for context: EagleAccessContext) -> EagleAccessRoute? {
        observedBuild = context.systemBuild
        return routeAvailable ? EagleAccessRoute(engineID: selectedEngineID, scope: selectedScope) : nil
    }
}
final class Logger { func log(_ message: String) {}; func divider() {} }
let globallogger = Logger()
struct EaglePrepareDiagnosticBatch {
    let lines: [String] = []
    let progress: Double? = nil
}
struct EaglePrepareDiagnosticBuffer {
    func takePending() -> EaglePrepareDiagnosticBatch { EaglePrepareDiagnosticBatch() }
}
var kernelResult: Int32 = 0
var primitiveReady = true
var nativeKernelBase: UInt64 = 1
var suspendKernel = false
let nativeEntered = DispatchSemaphore(value: 0)
let nativeProceed = DispatchSemaphore(value: 0)
var vfsResult: Int32 = 0
var vfsReady = true
var sandboxResult: Int32 = 0
var suspendVFS = false
var suspendSandbox = false
let stageEntered = DispatchSemaphore(value: 0)
let stageProceed = DispatchSemaphore(value: 0)
var nativeLogCallback: ((UnsafePointer<CChar>?) -> Void)?
var nativeProgressCallback: ((Double) -> Void)?
var nativeVFSLogCallback: (@convention(c) (UnsafePointer<CChar>?) -> Void)?
var nativeVFSProgressCallback: ((Double) -> Void)?
var nativeSandboxLogCallback: (@convention(c) (UnsafePointer<CChar>?) -> Void)?
func ds_run() -> Int32 {
    precondition(!Thread.isMainThread, "Native entry must stay on its worker")
    Events.shared.append("ds_run")
    #if !DISABLE_REMOTECALL
    let internalSession = RemoteCall()
    precondition(nativeLease.register(internalSession), "Prepare worker must permit internal persistence")
    nativeLease.closed(internalSession, result: 0)
    #endif
    if suspendKernel { nativeEntered.signal(); nativeProceed.wait() }
    "native callback".withCString { nativeLogCallback?($0) }
    nativeProgressCallback?(0.5)
    return kernelResult
}
func ds_is_ready() -> Bool {
    precondition(!Thread.isMainThread, "Primitive verification must remain on the native worker")
    #if !DISABLE_REMOTECALL
    precondition(nativeLease.isBound, "Primitive verification must retain the native lease")
    #endif
    Events.shared.append("verify.native")
    return primitiveReady
}
func ds_get_our_proc() -> UInt64 { 1 }
func ds_get_our_task() -> UInt64 { 1 }
func ds_get_kernel_base() -> UInt64 { nativeKernelBase }
func ds_get_kernel_slide() -> UInt64 { 1 }
func ds_kread64(_ address: UInt64) -> UInt64 { Events.shared.append("read64"); return address + 1 }
func ds_kread32(_ address: UInt64) -> UInt32 { Events.shared.append("read32"); return UInt32(address + 2) }
func ds_kwrite64(_ address: UInt64, _ value: UInt64) { Events.shared.append("write64") }
func ds_kwrite32(_ address: UInt64, _ value: UInt32) { Events.shared.append("write32") }
func vfs_init() -> Int32 {
    precondition(!Thread.isMainThread, "VFS initialization must stay on its worker")
    Events.shared.append("vfs_init")
    if suspendVFS { stageEntered.signal(); stageProceed.wait() }
    "vfs callback".withCString { nativeVFSLogCallback?($0) }
    nativeVFSProgressCallback?(0.5)
    return vfsResult
}
func vfs_isready() -> Bool { vfsReady }
struct vfs_entry_t { var name: [CChar]; var d_type: UInt8 }
var listingCountOverride: Int32?
func vfs_listdir(_ path: String, _ pointer: inout UnsafeMutablePointer<vfs_entry_t>?, _ count: inout Int32) -> Int32 {
    guard let listingCountOverride else { return -1 }
    pointer = .allocate(capacity: 1)
    pointer?.initialize(to: vfs_entry_t(name: [CChar](repeating: 0, count: 256), d_type: 0))
    count = listingCountOverride
    return 0
}
func vfs_freelisting(_ pointer: UnsafeMutablePointer<vfs_entry_t>) {
    pointer.deinitialize(count: 1)
    pointer.deallocate()
    Events.shared.append("vfs_listing_freed")
}
func vfs_filesize(_ path: String) -> Int64 { path == "test-file" ? 5 : -1 }
func vfs_read(_ path: String, _ buffer: inout [UInt8], _ size: Int, _ offset: off_t) -> Int {
    guard path == "test-file" else { return -1 }
    let bytes = Array("hello".utf8.prefix(size))
    for index in bytes.indices { buffer[index] = bytes[index] }
    return bytes.count
}
func vfs_write(_ path: String, _ buffer: UnsafeRawPointer, _ size: Int, _ offset: off_t) -> Int64 {
    Events.shared.append("vfs_write")
    return Int64(size)
}
func vfs_overwritefile(_ target: String, _ source: String) -> Int32 {
    Events.shared.append("vfs_overwritefile")
    return 0
}
func vfs_zerofile(_ path: UnsafePointer<CChar>) -> Int32 {
    Events.shared.append("vfs_zerofile")
    return 0
}
func vfs_zeropage(_ path: UnsafePointer<CChar>, _ offset: off_t) -> Int32 {
    Events.shared.append("vfs_zeropage")
    return 0
}
func sbx_escape(_ proc: UInt64) -> Int32 {
    precondition(!Thread.isMainThread, "Sandbox opening must stay on its worker")
    Events.shared.append("sbx_escape")
    if suspendSandbox { stageEntered.signal(); stageProceed.wait() }
    "sandbox callback".withCString { nativeSandboxLogCallback?($0) }
    return sandboxResult
}
func vfs_setlogcallback(_ callback: @convention(c) (UnsafePointer<CChar>?) -> Void) { nativeVFSLogCallback = callback }
func vfs_setprogresscallback(_ callback: @escaping (Double) -> Void) { nativeVFSProgressCallback = callback }
func sbx_setlogcallback(_ callback: @convention(c) (UnsafePointer<CChar>?) -> Void) { nativeSandboxLogCallback = callback }
func ds_set_log_callback(_ callback: @escaping (UnsafePointer<CChar>?) -> Void) {
    precondition(Thread.isMainThread, "Native callbacks must be configured on the main thread")
    Events.shared.append("configure.log")
    nativeLogCallback = callback
}
func ds_set_progress_callback(_ callback: @escaping (Double) -> Void) {
    precondition(Thread.isMainThread, "Native callbacks must be configured on the main thread")
    Events.shared.append("configure.progress")
    nativeProgressCallback = callback
}
var aslrstate = true
func getaslrstate() -> Bool { true }
func toggleaslr() -> Int32 { 0 }
// ASLR's native lease is exercised by verify_aslr_native_lease.py; this
// Prepare handoff fixture keeps it available without modeling that gate.
func eagle_rc_lease_begin_operation() -> Bool { true }
func eagle_rc_lease_end_operation() {}
struct EagleDarkSwordSandboxTokens: EagleSandboxTokenAccess {
    func tokenAddress(pid: Int32) -> UInt64? { 0x11 }
    func copyToken(pid: Int32) -> String? { "legacy-token" }
    func issueToken(extensionClass: String, path: String) -> String? { "legacy-extension" }
    func elevate() { Events.shared.append("legacy-elevate") }
}
struct EagleDarkSwordAPFSOwnership: EagleAPFSOwnershipAccess {
    func isAPFS(path: String) -> Bool { true }
    func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool {
        Events.shared.append("legacy-owner"); return true
    }
}
// The separate permission fixture compiles the real adapter. Prepare handoff
// only needs this capability's identity to type-check the selected engine.
struct EagleDarkSwordFilePermissions: EagleFilePermissionsAccess {
    func isReadyForPermission() -> Bool { false }
    func changeMode(path: String, mode: UInt16) -> Bool { false }
    func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool { false }
}
final class RemoteCall {
    let entered = DispatchSemaphore(value: 0)
    let proceed = DispatchSemaphore(value: 0)
    var result: Int32 = 0
    func destroy() -> Int32 {
        precondition(!Thread.isMainThread, "Old-session cleanup must stay on its worker")
        Events.shared.append("destroy.begin"); entered.signal(); proceed.wait()
        precondition(!Events.shared.all.contains("engine.install"), "Cleanup must retain the old engine")
        precondition(!Events.shared.all.contains("configure.log"), "Cleanup must retain old callbacks")
        Events.shared.append("destroy.selected-old")
        nativeLease.closed(self, result: result)
        Events.shared.append("destroy.end"); return result
    }
}
final class NativeLease {
    private let lock = NSLock()
    private var active: Set<UInt> = []
    private var token: UInt64 = 0
    private var nextToken: UInt64 = 1
    private var phase = "idle"
    private var bound = false
    private var poisoned = false
    var forceOldClosedFailure = false
    var forceBindFailure = false
    var forceFinishFailure = false

    private func identity(_ session: RemoteCall) -> UInt {
        UInt(bitPattern: Unmanaged.passUnretained(session).toOpaque())
    }
    func register(_ session: RemoteCall) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !poisoned && (token == 0 || (phase == "running" && bound && !Thread.isMainThread)) else {
            Events.shared.append("lease.construct.denied")
            return false
        }
        active.insert(identity(session))
        Events.shared.append(token == 0 ? "lease.construct" : "lease.internal.construct")
        return true
    }
    func addForeignSession() {
        lock.lock(); defer { lock.unlock() }
        active.insert(0xF00)
    }
    func closed(_ session: RemoteCall, result: Int32) {
        lock.lock(); defer { lock.unlock() }
        if result == 0 {
            active.remove(identity(session))
        } else {
            poisoned = true
        }
        Events.shared.append(result == 0 ? "lease.session.closed" : "lease.session.poisoned")
    }
    func tryPrepare(_ expected: UnsafeMutableRawPointer?) -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        let expectedIdentity = expected.map { UInt(bitPattern: $0) }
        let allowed = expectedIdentity.map { active == Set([$0]) } ?? active.isEmpty
        guard token == 0 && !poisoned && allowed else {
            Events.shared.append("lease.prepare.denied")
            return 0
        }
        token = nextToken
        nextToken += 1
        phase = "cleanup"
        Events.shared.append("lease.prepare.begin")
        return token
    }
    func oldClosed(_ candidate: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard candidate == token && token != 0 && phase == "cleanup" && active.isEmpty &&
              !forceOldClosedFailure && !poisoned else {
            poisoned = true
            Events.shared.append("lease.old.closed.failed")
            return false
        }
        phase = "ready"
        Events.shared.append("lease.old.closed")
        return true
    }
    func bind(_ candidate: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard candidate == token && token != 0 && phase == "ready" &&
              !forceBindFailure && !poisoned && !Thread.isMainThread else {
            poisoned = true
            Events.shared.append("lease.bind.failed")
            return false
        }
        phase = "running"
        bound = true
        Events.shared.append("lease.bind")
        return true
    }
    func unbind(_ candidate: UInt64) {
        lock.lock(); defer { lock.unlock() }
        precondition(candidate == token && phase == "running" && bound)
        bound = false
        Events.shared.append("lease.unbind")
    }
    func finish(_ candidate: UInt64) -> Bool {
        precondition(Thread.isMainThread, "Lease must close with Prepare state on the main thread")
        lock.lock(); defer { lock.unlock() }
        let allowed = candidate == token && token != 0 && phase == "running" &&
            !bound && active.isEmpty && !forceFinishFailure && !poisoned
        if !allowed { poisoned = true }
        token = 0
        phase = "idle"
        Events.shared.append(allowed ? "lease.finish" : "lease.finish.failed")
        return allowed
    }
    func abort(_ candidate: UInt64) {
        lock.lock(); defer { lock.unlock() }
        precondition(candidate == token && token != 0)
        token = 0
        phase = "idle"
        bound = false
        Events.shared.append("lease.abort")
    }
    var canConstruct: Bool {
        lock.lock(); defer { lock.unlock() }
        return !poisoned && token == 0
    }
    var isPoisoned: Bool {
        lock.lock(); defer { lock.unlock() }
        return poisoned
    }
    var isBound: Bool {
        lock.lock(); defer { lock.unlock() }
        return bound
    }
}
let nativeLease = NativeLease()
func eagle_rc_lease_try_prepare(_ expected: UnsafeMutableRawPointer?) -> UInt64 {
    nativeLease.tryPrepare(expected)
}
func eagle_rc_lease_old_closed(_ token: UInt64) -> Bool { nativeLease.oldClosed(token) }
func eagle_rc_lease_bind_worker(_ token: UInt64) -> Bool { nativeLease.bind(token) }
func eagle_rc_lease_unbind_worker(_ token: UInt64) { nativeLease.unbind(token) }
func eagle_rc_lease_finish_prepare(_ token: UInt64) -> Bool { nativeLease.finish(token) }
func eagle_rc_lease_abort_prepare(_ token: UInt64) { nativeLease.abort(token) }
struct EagleRemoteCallFactory {
    func destroy(_ session: RemoteCall?) -> Int32 { session?.destroy() ?? 0 }
}
final class EagleAccessManager {
    private let prepareDiagnostics = EaglePrepareDiagnosticBuffer()
    private func consumePrepareDiagnostics(_ batch: EaglePrepareDiagnosticBatch) {}
    private var prepareEngine: any EaglePrepareEngine = EagleDarkSwordPrepareEngine()
    private var prepareEngineGeneration = UUID()
    let remoteSessions = EagleRemoteCallSessionStore()
    let remoteFactory = EagleRemoteCallFactory()
    var fileopinprogress = false
    static let shared = EagleAccessManager()
    var dsrunning = false, rcrunning = false, rcSafetyLocked = false
    var remoteCallAdmission: EagleRemoteCallAdmission {
        EagleRemoteCallAdmission(
            fileOperationInProgress: fileopinprogress,
            remoteRunning: rcrunning,
            freshSessionInFlight: remoteSessions.freshSessionInFlight,
            nativeCallInFlight: remoteSessions.nativeCallInFlight,
            safetyLocked: rcSafetyLocked
        )
    }
    var dsready = false { didSet { Events.shared.append("dsready:\(dsready)") } }
    var dsfailed = false, dsattempted = false
    var kaccessready = false
    var kaccesserror: String?, testresult: String?
    var hasOffsets = false
    var usesEngineCompatibility = false
    var vfsready = false, vfsattempted = false, vfsfailed = false, vfsrunning = false
    var sbxready = false, sbxattempted = false, sbxfailed = false, sbxrunning = false
    var vfsprogress = 0.0 { didSet { Events.shared.append("vfs-progress:\(vfsprogress)") } }
    var vfsinitlog = ""
    static let vfslogcallback: @convention(c) (UnsafePointer<CChar>?) -> Void = { _ in }
    static let sbxlogcallback: @convention(c) (UnsafePointer<CChar>?) -> Void = { _ in }
    var rcready = false, rcfailed = false
    var rcLastError: String?, rcSafetyReason: String?, rcNativeCallLabel: String?
    var dsprogress = 0.0
    var kernbase: UInt64 = 0, kernslide: UInt64 = 0
    var prepareAttemptID: String?
    var log = ""
    var sbProc: RemoteCall? {
        get { remoteSessions.session }
        set {
            if let newValue { precondition(nativeLease.register(newValue)) }
            remoteSessions.replaceSession(newValue)
        }
    }
    nonisolated func enqueueDSLog(_ message: String) { Events.shared.append("log:\(message)") }
    nonisolated func enqueueDSProgress(_ progress: Double) { Events.shared.append("progress:\(progress)") }
    func logmsg(_ message: String) { Events.shared.append("app-log:\(message)") }
    func quarantineRemoteCall(reason: String) { rcSafetyLocked = true; rcready = false }
'''.replace('get { storedSBProc }; set', 'get { storedSBProc } set')

def engine_source(path):
    source = (root / path).read_text()
    if path == app_source_path("EagleAdapters/Access/EagleDarkSwordPrepareEngine.swift"):
        # This fixture exercises Prepare handoff, not vnode capture. Keep the
        # real adapter and substitute only the device-only capture operation.
        capture = declaration(source, "private nonisolated struct EagleDarkSwordKernelCacheCapture")
        source = source.replace(capture, '''private nonisolated struct EagleDarkSwordKernelCacheCapture: EagleKernelCacheCaptureAccess {
    func captureKernelCache(validatePublished: () -> Bool) -> EagleKernelCacheCaptureResult { .failed }
}''')
    return source

engine_sources = "\n".join(
    engine_source(path)
    for path in (
        app_source_path("EagleCore/Access/EagleVFSReadAccess.swift"),
        app_source_path("EagleCore/Access/EagleVFSWriteAccess.swift"),
        app_source_path("EagleCore/Access/EagleVFSOperationGate.swift"),
        app_source_path("EagleCore/Access/EagleKernelPrimitiveAccess.swift"),
        app_source_path("EagleCore/Access/EagleSandboxTokenAccess.swift"),
        app_source_path("EagleCore/Access/EagleAPFSOwnershipAccess.swift"),
        app_source_path("EagleCore/Access/EagleFilePermissionsAccess.swift"),
        app_source_path("EagleCore/Access/EagleRemoteCallAdmission.swift"),
        app_source_path("EagleCore/Access/EaglePrepareEngine.swift"),
        app_source_path("EagleAdapters/Access/EagleRemoteCallSessionStore.swift"),
        app_source_path("EagleAdapters/Access/EagleRemoteCallHandoff.swift"),
        app_source_path("EagleAdapters/Access/EagleDarkSwordPrepareEngine.swift"),
        app_source_path("EagleAdapters/Access/EaglePrepareEngineRegistry.swift"),
        app_source_path("EagleAdapters/Access/EaglePrepareRunCoordinator.swift"),
        app_source_path("EagleAdapters/Access/EaglePrepareSubsystemCoordinator.swift"),
        app_source_path("EagleAdapters/Access/EaglePrepareStartCoordinator.swift"),
    )
)
engine_sources += "\n" + cache_gate
swift = swift.replace("final class EagleAccessManager {", engine_sources + "\n@MainActor\nfinal class EagleAccessManager: EaglePrepareStartHost {")
install_engine = block("func installPrepareEngine(")
assert install_engine.count("prepareEngine = engine") == 1
swift += install_engine.replace(
    "prepareEngine = engine",
    'precondition(Thread.isMainThread, "Engine installation must run on the main thread"); '
    'Events.shared.append("engine.install"); prepareEngine = engine',
) + "\n"
swift += block("func installPrepareAttempt(") + "\n"
swift += block("func flushPrepareDiagnostics(") + "\n"
swift += "@discardableResult\n" + block("func run(completion:") + "\n"
swift += block("func runLab(cacheReservation:") + "\n"
swift += block("func vfsinit(completion:") + "\n"
swift += block("func sbxescape(cacheReservation existingReservation:") + "\n"
swift += block("func vfslistdir(path:") + "\n"
swift += block("func vfsread(path:") + "\n"
swift += block("func vfssize(path:") + "\n"
swift += block("func vfswrite(path:") + "\n"
swift += block("func vfsoverwritefromlocalpath(target:") + "\n"
swift += block("func vfszeropage(at ") + "\n"
swift += block("func kread64(address:") + "\n"
swift += block("func currentProcessAddress()") + "\n"
swift += block("func currentTaskAddress()") + "\n"
swift += block("func currentKernelBase()") + "\n"
swift += block("func kwrite64(address:") + "\n"
swift += block("func kread32(address:") + "\n"
swift += block("func kwrite32(address:") + "\n}\n"
swift += r'''
func require(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { print("FAIL: \(message) — \(Events.shared.all)"); exit(1) }
}
@MainActor func runScenario() {
let scenario = CommandLine.arguments[1]
let blockedRoute = ["unknown-engine", "kernel-stage", "lab-scope-rejected", "no-route"].contains(scenario)
if scenario == "unknown-engine" { selectedEngineID = "unregistered" }
if scenario == "kernel-stage" { selectedScope = .kernelStageOnly }
if scenario == "lab-scope-rejected" {
    executionRoute = .a18KernelStageLab
    selectedScope = .kernelStageOnly
}
if scenario == "no-route" { routeAvailable = false }
// This synthetic full-scope case checks journal ownership only. The real
// private kernel-stage route is covered by lab-scope-rejected above.
if scenario == "lab-journal" { executionRoute = .a18KernelStageLab }
if scenario == "journal-unavailable" { journalAvailable = false }
if scenario == "build-trimmed" { systemBuildInput = " 22F76\n " }
if scenario == "build-empty" { systemBuildInput = " \n " }
if scenario == "build-nil" { systemBuildInput = nil }
if scenario == "host-disappeared-vfs" || scenario == "host-disappeared-sandbox" {
    var transient: EagleAccessManager? = EagleAccessManager()
    transient!.dsready = true
    transient!.hasOffsets = true
    let sandboxStage = scenario == "host-disappeared-sandbox"
    suspendVFS = !sandboxStage
    suspendSandbox = sandboxStage
    var completions = 0
    var completion: Bool?
    if sandboxStage {
        transient!.sbxescape { result in completions += 1; completion = result }
    } else {
        transient!.vfsinit { result in completions += 1; completion = result }
    }
    require(stageEntered.wait(timeout: .now() + 2) == .success,
            "Native subsystem worker did not reach checkpoint")
    require(EagleKernelCacheOperation.tryRun { true } == nil,
            "Subsystem worker released cache admission before native return")
    weak var releasedHost: EagleAccessManager?
    releasedHost = transient
    transient = nil
    require(releasedHost == nil, "Subsystem worker retained a disappeared host")
    stageProceed.signal()
    let deadline = Date().addingTimeInterval(3)
    while completion == nil && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
    require(completion == false && completions == 1,
            "Disappeared subsystem host must report failure once")
    require(EagleKernelCacheOperation.tryRun { true } == true,
            "Disappeared subsystem host retained cache admission")
    print("PASS: \(scenario)")
    return
}
if scenario.hasPrefix("host-disappeared-") {
    var transient: EagleAccessManager? = EagleAccessManager()
    let remote = RemoteCall()
    let nativePending = scenario == "host-disappeared-native"
    if nativePending { suspendKernel = true } else { transient!.sbProc = remote }
    if scenario == "host-disappeared-failed-cleanup" { remote.result = -1 }
    var completions = 0
    var completion: Bool?
    transient!.run { result in
        precondition(Thread.isMainThread, "Prepare completion must run on the main thread")
        completions += 1
        completion = result
    }
    if nativePending {
        let nativeDeadline = Date().addingTimeInterval(2)
        while nativeEntered.wait(timeout: .now()) != .success && Date() < nativeDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        require(Events.shared.all.contains("ds_run"), "Native entry must start")
    } else {
        require(remote.entered.wait(timeout: .now() + 2) == .success, "Cleanup must start")
    }
    weak var releasedHost: EagleAccessManager?
    releasedHost = transient
    transient = nil
    require(releasedHost == nil, "Coordinator must not retain a disappeared host")
    if nativePending { nativeProceed.signal() } else { remote.proceed.signal() }
    let deadline = Date().addingTimeInterval(3)
    while completion == nil && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
    require(completion == false && completions == 1, "Disappeared host must complete failure once")
    let events = Events.shared.all
    require(events.last == "failed", "Disappeared host must finish its attempt journal")
    require(events.filter { $0 == "lease.prepare.begin" }.count == 1,
            "Disappeared host must have one native reservation")
    require(events.filter { $0 == "lease.abort" || $0 == "lease.finish" }.count == 1,
            "Disappeared host must close its native reservation once")
    if !nativePending {
        require(!events.contains("engine.install") && !events.contains("configure.log") &&
                !events.contains("ds_run"), "Disappeared host must not activate a new engine")
    }
    print("PASS: \(scenario)")
    return
}
let manager = EagleAccessManager.shared
if scenario == "invalid-prepare-reservation" {
    let actualOwner = EagleKernelCacheOperation.tryBegin()!
    var completion: Bool?
    manager.runLab(cacheReservation: UUID(), onAdmitted: {
        Events.shared.append("lab.journal.begin")
        return true
    }) { completion = $0 }
    require(completion == false && EagleKernelCacheOperation.owns(actualOwner),
            "An unowned lab reservation must not enter Prepare or release another owner")
    require(!Events.shared.all.contains("lab.journal.begin") &&
            !Events.shared.all.contains("ds_run") &&
            !Events.shared.all.contains("armed"),
            "An unowned lab reservation entered native work")
    EagleKernelCacheOperation.finish(actualOwner)
    print("PASS: invalid-prepare-reservation")
    return
}
if ["lab-route-denied", "lab-lease-denied", "lab-journal-refused"].contains(scenario) {
    if scenario == "lab-route-denied" { routeAvailable = false }
    if scenario == "lab-lease-denied" { nativeLease.addForeignSession() }
    let reservation = EagleKernelCacheOperation.tryBegin()!
    var completion: Bool?
    var admissionCalls = 0
    manager.runLab(cacheReservation: reservation, onAdmitted: {
        admissionCalls += 1
        Events.shared.append("lab.journal.begin")
        return scenario != "lab-journal-refused"
    }) { completion = $0 }
    require(completion == false,
            "Denied private lab admission must complete synchronously")
    let expectedCalls = scenario == "lab-journal-refused" ? 1 : 0
    require(admissionCalls == expectedCalls,
            "Denied route or lease consumed the private one-shot journal")
    require(!Events.shared.all.contains("ds_run") &&
            !Events.shared.all.contains("armed") &&
            manager.remoteSessions.generation == 0 && !manager.dsattempted,
            "Denied private lab request changed state or entered native work")
    require(EagleKernelCacheOperation.tryRun { true } == true,
            "Denied private lab request retained cache admission")
    if scenario == "lab-journal-refused" {
        require(Events.shared.all.filter { $0 == "lease.abort" }.count == 1 &&
                !nativeLease.isPoisoned,
                "Journal refusal must release the native lease without poisoning")
    }
    print("PASS: \(scenario)")
    return
}
if scenario == "lab-admitted-order" {
    executionRoute = .a18KernelStageLab
    let reservation = EagleKernelCacheOperation.tryBegin()!
    var completion: Bool?
    manager.runLab(cacheReservation: reservation, onAdmitted: {
        Events.shared.append("lab.journal.begin")
        offsets_init()
        Events.shared.append("lab.offsets.initialized")
        return true
    }) { completion = $0 }
    let deadline = Date().addingTimeInterval(3)
    while completion == nil && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
    let events = Events.shared.all
    require(completion == true && events.contains("ds_run"),
            "Admitted private lab did not finish the kernel stage")
    require(events.firstIndex(of: "lease.prepare.begin")! <
            events.firstIndex(of: "lab.journal.begin")! &&
            events.firstIndex(of: "lab.journal.begin")! <
            events.firstIndex(of: "offsets.init")! &&
            events.firstIndex(of: "offsets.init")! <
            events.firstIndex(of: "ds_run")!,
            "Lease, durable journal, offsets and kernel entry ran out of order")
    require(!events.contains("armed") && EagleKernelCacheOperation.tryRun { true } == true,
            "Private lab used public journal or retained cache admission")
    print("PASS: lab-admitted-order")
    return
}
let legacyComponents = EagleDarkSwordPrepareEngine()
require(legacyComponents.sandboxTokens.tokenAddress(pid: 1) == 0x11 &&
        legacyComponents.sandboxTokens.copyToken(pid: 1) == "legacy-token" &&
        legacyComponents.apfsOwnership.isAPFS(path: "test"),
        "Legacy Prepare engine must retain its token and APFS adapters")
func rejectUnpreparedStages() {
    let eventCount = Events.shared.all.count
    var vfs: Bool?, sandbox: Bool?
    manager.vfsinit { vfs = $0 }
    manager.sbxescape { sandbox = $0 }
    require(vfs == false && sandbox == false, "Unprepared stages must reject synchronously")
    require(Events.shared.all.count == eventCount && !manager.vfsattempted && !manager.sbxattempted,
            "Rejected stages must not enter native work or alter the journal")
}
rejectUnpreparedStages()
manager.hasOffsets = true
rejectUnpreparedStages()
manager.hasOffsets = false
require(manager.kread64(address: 10) == 0 && manager.kread32(address: 10) == 0, "Reads require Prepare")
require(manager.currentProcessAddress() == 0 && manager.currentTaskAddress() == 0 &&
        manager.currentKernelBase() == 0, "Kernel identities require verified Prepare")
manager.kwrite64(address: 10, value: 20)
manager.kwrite32(address: 10, value: 20)
require(!Events.shared.all.contains("write64") && !Events.shared.all.contains("write32"), "Writes require Prepare")
var completion: Bool?
let remote = RemoteCall()
if scenario != "no-session" { manager.sbProc = remote }
if blockedRoute || scenario.hasPrefix("admission-") || scenario == "lease-reject" {
    manager.kaccessready = true; manager.log = "keep log"
    manager.prepareAttemptID = "previous"
}
if scenario == "lease-reject" {
    nativeLease.addForeignSession()
    manager.dsready = true; manager.rcready = true; manager.dsprogress = 0.4
    manager.rcLastError = "old"
}
if scenario == "lease-old-close-failure" { nativeLease.forceOldClosedFailure = true }
if scenario == "lease-bind-failure" { nativeLease.forceBindFailure = true }
if scenario == "lease-finish-failure" { nativeLease.forceFinishFailure = true }
switch scenario {
case "admission-busy": manager.dsrunning = true
case "admission-file": manager.fileopinprogress = true
case "admission-vfs": manager.vfsrunning = true
case "admission-sandbox": manager.sbxrunning = true
case "admission-remote": manager.rcrunning = true
case "admission-fresh": manager.remoteSessions.beginFreshSession()
case "admission-native": require(manager.remoteSessions.beginExclusiveCall(label: "owner"), "Missing native reservation")
case "admission-locked": manager.rcSafetyLocked = true; manager.rcSafetyReason = "locked reason"
default: break
}
if scenario == "state-reset" {
    manager.kaccessready = true; manager.kaccesserror = "old"; manager.testresult = "old"
    manager.vfsready = true; manager.vfsattempted = true; manager.vfsfailed = true
    manager.vfsprogress = 0.8; manager.vfsinitlog = "keep VFS log"
    manager.sbxready = true; manager.sbxattempted = true; manager.sbxfailed = true
    manager.kernbase = 99; manager.kernslide = 99; manager.hasOffsets = true
    manager.rcready = true; manager.rcfailed = true; manager.rcLastError = "old"
    manager.dsready = true; manager.dsfailed = true; manager.dsprogress = 0.8; manager.log = "old"
}
if scenario == "cleanup-failure" { remote.result = -1 }
if scenario == "kernel-failure" { kernelResult = -1 }
if scenario == "invalid-primitive" { primitiveReady = false }
if scenario == "vfs-failure" { vfsResult = -1 }
if scenario == "vfs-not-ready" { vfsReady = false }
if scenario == "sandbox-failure" { sandboxResult = -1 }
suspendVFS = scenario == "vfs-pending"
suspendSandbox = scenario == "sandbox-pending" || scenario == "sandbox-journal"
let cacheBlocker = scenario == "cache-busy" ? EagleKernelCacheOperation.tryBegin() : nil
var completions = 0
let cacheReserved = manager.run {
    precondition(Thread.isMainThread, "Prepare completion must run on the main thread")
    completions += 1
    completion = $0
}
if scenario == "cache-busy" {
    require(cacheBlocker != nil && !cacheReserved &&
            completion == false && completions == 1,
            "An active kernelcache owner must reject Prepare")
    require(!Events.shared.all.contains("offsets.init") &&
            !Events.shared.all.contains("armed") && !Events.shared.all.contains("ds_run"),
            "Rejected cache admission must not initialize offsets or enter native work")
    require(manager.sbProc === remote && manager.remoteSessions.generation == 0,
            "Rejected cache admission must preserve the current session")
    EagleKernelCacheOperation.finish(cacheBlocker!)
    print("PASS: cache-busy")
    return
}
require(cacheReserved,
        "A route, lease or native rejection was confused with cache contention")
if blockedRoute || scenario.hasPrefix("admission-") || scenario == "lease-reject" {
    require(completion == false && completions == 1, "Rejected request must complete synchronously once")
    require(manager.kaccessready && manager.log == "keep log" && manager.prepareAttemptID == "previous",
            "Rejected request must not reset state or replace the attempt")
    require(manager.sbProc === remote && manager.remoteSessions.generation == 0,
            "Rejected request must not detach or invalidate the session")
    require(!manager.dsattempted && !Events.shared.all.contains("armed") && !Events.shared.all.contains("ds_run"),
            "Rejected request must not record or enter Prepare")
    if scenario == "admission-vfs" { require(manager.vfsrunning, "VFS worker state must remain active") }
    if scenario == "admission-sandbox" { require(manager.sbxrunning, "Sandbox worker state must remain active") }
    require(remote.entered.wait(timeout: .now()) == .timedOut, "Rejected request must not start cleanup")
    if scenario == "admission-locked" { require(manager.rcLastError == "locked reason", "Lock diagnostic changed") }
    if scenario == "lease-reject" {
        require(manager.dsready && manager.rcready && manager.dsprogress == 0.4,
                "Native lease rejection must preserve readiness and progress")
        require(manager.rcLastError?.contains("Native RemoteCall work") == true,
                "Native lease rejection needs a clear diagnostic")
        require(Events.shared.all.contains("lease.prepare.denied") &&
                !Events.shared.all.contains("lease.prepare.begin"),
                "Native lease rejection must occur before changing attempt state")
    }
    require(EagleKernelCacheOperation.tryRun { true } == true,
            "Rejected Prepare retained its kernelcache reservation")
    print("PASS: \(scenario)")
    return
}
if scenario == "state-reset" {
    require(!manager.kaccessready && manager.kaccesserror == nil && manager.testresult == nil, "Access state was not reset")
    require(!manager.vfsready && !manager.vfsattempted && !manager.vfsfailed && !manager.vfsrunning && manager.vfsprogress == 0, "VFS state was not reset")
    require(!manager.sbxready && !manager.sbxattempted && !manager.sbxfailed && !manager.sbxrunning, "Sandbox state was not reset")
    require(manager.kernbase == 0 && manager.kernslide == 0 && !manager.rcready && !manager.rcfailed && manager.rcLastError == nil, "Native session state was not reset")
    require(manager.dsrunning && !manager.dsready && !manager.dsfailed && manager.dsattempted && manager.dsprogress == 0, "New attempt status changed")
    require(manager.log.isEmpty && manager.vfsinitlog == "keep VFS log" && manager.hasOffsets, "Unrelated state was cleared")
}
if scenario != "no-session" && !blockedRoute {
    require(remote.entered.wait(timeout: .now() + 2) == .success, "Old session cleanup must start")
    require(EagleKernelCacheOperation.tryRun { true } == nil,
            "Kernelcache work entered while Prepare still owns native state")
    require(manager.dsrunning && !manager.dsready, "Prepare must stay pending with readiness cleared during cleanup")
    require(Events.shared.all.contains("lease.prepare.begin") && !nativeLease.canConstruct,
            "Native reservation must reject a new RemoteCall during cleanup")
    require(!nativeLease.register(RemoteCall()), "Late RemoteCall construction must be rejected")
    require(!Events.shared.all.contains("engine.install") &&
            !Events.shared.all.contains("configure.log") &&
            !Events.shared.all.contains("configure.progress"),
            "Engine and native callbacks must stay unchanged during cleanup")
    require(!Events.shared.all.contains("ds_run"), "Kernel entry must wait for cleanup")
    if scenario == "pending" {
        require(!Events.shared.all.contains("darkSwordRunning"), "Journal cannot claim DarkSword ran during pending cleanup")
    }
    var rival: Bool?
    manager.run { rival = $0 }
    require(rival == false && manager.dsrunning, "Concurrent Prepare rejected during cleanup")
    if scenario == "journal-ownership" { manager.prepareAttemptID = "replacement" }
    remote.proceed.signal()
}
let deadline = Date().addingTimeInterval(3)
while completion == nil && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
require(completion != nil && !manager.dsrunning, "Completion must leave no running flag")
require(completions == 1, "Prepare must complete once")
require(EagleKernelCacheOperation.tryRun { true } == true,
        "Completed Prepare did not release kernelcache admission")
let events = Events.shared.all
if scenario == "lab-journal" || scenario == "journal-unavailable" {
    require(completion == true && manager.dsready && manager.prepareAttemptID == nil, "Nil journal ID must preserve execution behavior")
    require(!events.contains("armed") && !events.contains("darkSwordRunning") && !events.contains("darkSwordReady"), "No public journal record may be modified without an attempt ID")
    require(events.filter { $0.hasPrefix("journal-begin:") }.count == (scenario == "lab-journal" ? 0 : 1), "Private lab journal must not be replaced")
    print("PASS: \(scenario)")
    return
}
let expectedBuild: String? = scenario == "build-nil" ? nil : (scenario == "build-empty" ? "" : "22F76")
require(observedBuild == expectedBuild, "Build normalization changed before route selection")
require(events.contains("journal-begin:stableLegacy:iPhone17,3:\(expectedBuild?.isEmpty == false ? expectedBuild! : "unknown")"), "Journal build fallback changed")
if scenario == "state-reset" { manager.hasOffsets = false }
require(!events.contains("journal-owner:replacement"), "Completion must not write another attempt's journal")
if scenario == "journal-ownership" { manager.prepareAttemptID = "attempt" }
#if !DISABLE_REMOTECALL
require(events.filter { $0 == "lease.prepare.begin" }.count == 1 &&
        events.firstIndex(of: "lease.prepare.begin")! < events.firstIndex(where: { $0.hasPrefix("journal-begin:") || $0 == "destroy.begin" })!,
        "Native reservation must precede journal and remote teardown")
#endif
if blockedRoute {
    require(completion == false && !events.contains("ds_run") && !events.contains("armed") &&
            !events.contains("engine.install") && !events.contains("configure.log"),
            "Unregistered or limited route entered Prepare")
} else if scenario == "cleanup-failure" {
    require(completion == false && !manager.dsready && manager.rcSafetyLocked && manager.sbProc == nil,
            "Failed cleanup remains hidden")
    require(manager.remoteSessions.quarantinedSessions.contains(where: { $0 === remote }), "Failed cleanup remains retained")
    require(events.contains("destroy.selected-old") && !events.contains("engine.install") &&
            !events.contains("configure.log") && !events.contains("configure.progress") &&
            !events.contains("ds_run"), "Failed cleanup never activates or enters the new engine")
    require(events.filter { $0 == "lease.abort" }.count == 1 && nativeLease.isPoisoned &&
            !nativeLease.canConstruct, "Failed cleanup must poison and abort the native reservation once")
    require(events.last == "failed" && !events.contains("darkSwordRunning"), "Failed cleanup must finish its journal without claiming kernel entry")
} else if ["lease-old-close-failure", "lease-bind-failure", "lease-finish-failure"].contains(scenario) {
    require(completion == false && !manager.dsready && manager.dsfailed && manager.rcSafetyLocked,
            "Native lease failure must not publish readiness")
    require(nativeLease.isPoisoned && !nativeLease.canConstruct,
            "Native lease failure must block later RemoteCall work")
    if scenario == "lease-old-close-failure" {
        require(events.contains("lease.old.closed.failed") && events.filter { $0 == "lease.abort" }.count == 1 &&
                !events.contains("engine.install") && !events.contains("ds_run"),
                "Old-session close failure must abort before engine activation")
    } else if scenario == "lease-bind-failure" {
        require(events.contains("lease.bind.failed") && events.filter { $0 == "lease.abort" }.count == 1 &&
                events.contains("engine.install") && !events.contains("ds_run"),
                "Worker binding failure must abort before native entry")
    } else {
        require(events.contains("lease.finish.failed") && events.filter { $0 == "ds_run" }.count == 1 &&
                !events.contains("darkSwordReady") && !events.contains("dsready:true"),
                "Final lease failure must reject readiness before publishing success")
    }
    require(events.last == "failed", "Native lease failure must finish the attempt journal as failed")
} else {
    require(events.filter { $0 == "ds_run" }.count == 1, "Exactly one kernel call")
    #if !DISABLE_REMOTECALL
    require(nativeLease.canConstruct && !nativeLease.isPoisoned &&
            events.filter { $0 == "lease.finish" }.count == 1 &&
            !events.contains("lease.abort"),
            "Successful native entry must close its lease exactly once")
    require(events.contains("lease.internal.construct") && events.contains("lease.session.closed"),
            "Prepare worker must permit and close its internal persistence session")
    require(events.firstIndex(of: "lease.old.closed")! < events.firstIndex(of: "engine.install")! &&
            events.firstIndex(of: "lease.bind")! < events.firstIndex(of: "ds_run")! &&
            events.firstIndex(of: "ds_run")! < events.firstIndex(of: "lease.unbind")! &&
            events.firstIndex(of: "lease.unbind")! < events.firstIndex(of: "lease.finish")!,
            "Native lease must cover entry and primitive verification")
    if scenario != "kernel-failure" {
        require(events.firstIndex(of: "ds_run")! < events.firstIndex(of: "verify.native")! &&
                events.firstIndex(of: "verify.native")! < events.firstIndex(of: "lease.unbind")!,
                "Primitive verification must occur inside the native lease")
    }
    #endif
    require(events.filter { $0 == "engine.install" }.count == 1 &&
            events.filter { $0 == "configure.log" }.count == 1 &&
            events.filter { $0 == "configure.progress" }.count == 1,
            "Engine and native callbacks must be installed exactly once")
    require(events.contains("log:(ds) native callback"), "Native log callback reaches Eagle")
    require(events.contains("progress:0.5"), "Native progress callback reaches Eagle")
    require(events.firstIndex(of: "engine.install")! < events.firstIndex(of: "configure.log")! &&
            events.firstIndex(of: "configure.log")! < events.firstIndex(of: "configure.progress")! &&
            events.firstIndex(of: "configure.progress")! < events.firstIndex(of: "darkSwordRunning")! &&
            events.firstIndex(of: "darkSwordRunning")! < events.firstIndex(of: "ds_run")!,
            "Install, callback registration, journal, and native entry must remain ordered")
    if scenario != "no-session" {
        require(events.firstIndex(of: "destroy.selected-old")! < events.firstIndex(of: "destroy.end")! &&
                events.firstIndex(of: "destroy.end")! < events.firstIndex(of: "engine.install")!,
                "Old-session cleanup must finish before engine activation")
    }
    let expected = scenario != "kernel-failure" && scenario != "invalid-primitive"
    #if !DISABLE_REMOTECALL
    if expected {
        require(events.firstIndex(of: "lease.finish")! < events.lastIndex(of: "dsready:true")!,
                "Prepare must close its native gate before publishing readiness")
    }
    #endif
    require(completion == expected && manager.dsready == expected && manager.dsfailed != expected, "Kernel result and primitive verification both matter")
    require(events.last == (expected ? "darkSwordReady" : "failed"), "Journal matches actual result")
    if expected {
        require(manager.currentProcessAddress() == 1 && manager.currentTaskAddress() == 1 &&
                manager.currentKernelBase() == 1, "Selected engine identities must be live")
        nativeKernelBase = 3
        require(manager.currentKernelBase() == 3 && manager.kernbase == 1,
                "Kernel-base accessor must query the selected engine, not the published snapshot")
        nativeKernelBase = 1
        require(manager.kread64(address: 10) == 11 && manager.kread32(address: 10) == 12, "Verified reads use engine")
        manager.kwrite64(address: 10, value: 20)
        manager.kwrite32(address: 10, value: 20)
        require(Events.shared.all.contains("write64") && Events.shared.all.contains("write32"), "Verified writes use engine")
        rejectUnpreparedStages()
        manager.hasOffsets = true
        if scenario == "sandbox-handoff" || scenario == "sandbox-handoff-rejected" {
            let reservation = EagleKernelCacheOperation.tryBegin()!
            let rejected = scenario == "sandbox-handoff-rejected"
            if rejected { manager.hasOffsets = false }
            suspendSandbox = !rejected
            var sandboxCompletion: Bool?
            var sandboxCompletions = 0
            manager.sbxescape(cacheReservation: reservation) { result in
                sandboxCompletions += 1
                sandboxCompletion = result
            }
            if !rejected {
                require(stageEntered.wait(timeout: .now() + 2) == .success,
                        "Borrowed-token sandbox worker did not reach checkpoint")
                require(EagleKernelCacheOperation.tryRun { true } == nil,
                        "Borrowed token was released during sandbox work")
                stageProceed.signal()
            }
            let sandboxDeadline = Date().addingTimeInterval(3)
            while sandboxCompletion == nil && Date() < sandboxDeadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            require(sandboxCompletion == !rejected && sandboxCompletions == 1,
                    "Borrowed-token sandbox completion changed")
            require(EagleKernelCacheOperation.tryRun { true } == true,
                    "Borrowed-token sandbox did not release admission")
            print("PASS: \(scenario)")
            return
        }
        if scenario == "vfs-pending" { manager.vfsready = true }
        var vfsCompletion: Bool?
        var vfsCompletions = 0
        manager.vfsinit {
            precondition(Thread.isMainThread)
            vfsCompletions += 1; vfsCompletion = $0
        }
        if suspendVFS {
            require(stageEntered.wait(timeout: .now() + 2) == .success, "VFS worker did not reach checkpoint")
            require(EagleKernelCacheOperation.tryRun { true } == nil,
                    "Kernelcache operation entered during VFS native work")
            require(!manager.vfsready, "Pending VFS init must clear prior ready state")
            var rival: Bool?
            manager.vfsinit { rival = $0 }
            require(rival == false && manager.vfsrunning && vfsCompletion == nil,
                    "Concurrent VFS initialization must be rejected while the first is pending")
            var restart: Bool?
            let generation = manager.remoteSessions.generation
            let beginCount = Events.shared.all.filter { $0.hasPrefix("journal-begin:") }.count
            manager.run { restart = $0 }
            require(restart == false && manager.vfsrunning && manager.dsready,
                    "Prepare must reject while the prior VFS worker is pending")
            require(manager.remoteSessions.generation == generation &&
                    Events.shared.all.filter { $0.hasPrefix("journal-begin:") }.count == beginCount,
                    "Rejected Prepare must not detach the session or start another journal")
            stageProceed.signal()
        }
        let vfsDeadline = Date().addingTimeInterval(3)
        while vfsCompletion == nil && Date() < vfsDeadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        let expectVFS = scenario != "vfs-failure" && scenario != "vfs-not-ready"
        require(vfsCompletion == expectVFS && manager.vfsready == expectVFS && manager.vfsfailed != expectVFS, "VFS return code and readiness both matter")
        require(vfsCompletions == 1 && !manager.vfsrunning && manager.vfsprogress == 1,
                "VFS must finish once and clear its running status")
        require(EagleKernelCacheOperation.tryRun { true } == true,
                "VFS completion did not release kernelcache admission")
        require(Events.shared.all.filter { $0 == "vfs_init" }.count == 1, "Only one VFS worker may enter")
        require(Events.shared.all.contains("vfs_init"), "VFS native entry is reached")
        require(manager.vfsinitlog.contains("(vfs) vfs callback"), "VFS log reaches Eagle")
        require(Events.shared.all.contains("vfs-progress:0.5"), "VFS progress reaches Eagle")
        if expectVFS {
            require(manager.vfssize(path: "test-file") == 5, "File size uses engine read access")
            let read = manager.vfsread(path: "test-file", maxSize: 3)
            require(read == Data("hel".utf8), "Bounded VFS read uses engine access")
            require(manager.vfslistdir(path: "missing") == nil, "Failed directory listing remains nil")
            for invalidCount: Int32 in [-1, 10001] {
                listingCountOverride = invalidCount
                let freesBefore = Events.shared.all.filter { $0 == "vfs_listing_freed" }.count
                require(manager.vfslistdir(path: "invalid-count") == nil,
                        "Invalid native directory count must fail")
                require(Events.shared.all.filter { $0 == "vfs_listing_freed" }.count == freesBefore + 1,
                        "Invalid directory listing must be freed")
            }
            listingCountOverride = nil
            let beforeWrite = EagleVFSOperationGate.mutationGeneration()
            require(manager.vfswrite(path: "test-file", data: Data("ok".utf8)), "VFS write uses engine access")
            require(!EagleVFSOperationGate.isUnchanged(since: beforeWrite),
                    "VFS write must invalidate an in-progress export")
            let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try! Data("ok".utf8).write(to: source)
            let beforeOverwrite = EagleVFSOperationGate.mutationGeneration()
            require(manager.vfsoverwritefromlocalpath(target: "target", source: source.path), "VFS overwrite uses engine access")
            require(!EagleVFSOperationGate.isUnchanged(since: beforeOverwrite),
                    "VFS overwrite must invalidate an in-progress export")
            try? FileManager.default.removeItem(at: source)
            let beforeZero = EagleVFSOperationGate.mutationGeneration()
            require(manager.vfszeropage(at: "target", dumb: true), "Full-file zero uses engine access")
            require(!EagleVFSOperationGate.isUnchanged(since: beforeZero),
                    "VFS zero must invalidate an in-progress export")
            require(manager.vfszeropage(at: "target", dumb: false), "First-page zero uses engine access")
            var sandboxCompletion: Bool?
            var sandboxCompletions = 0
            if scenario == "sandbox-pending" { manager.sbxready = true }
            manager.sbxescape {
                precondition(Thread.isMainThread)
                sandboxCompletions += 1; sandboxCompletion = $0
            }
            if suspendSandbox {
                require(stageEntered.wait(timeout: .now() + 2) == .success, "Sandbox worker did not reach checkpoint")
                require(EagleKernelCacheOperation.tryRun { true } == nil,
                        "Kernelcache operation entered during sandbox native work")
                require(!manager.sbxready, "Pending sandbox open must clear prior ready state")
                var rival: Bool?
                manager.sbxescape { rival = $0 }
                require(rival == false && manager.sbxrunning && sandboxCompletion == nil,
                        "Concurrent sandbox opening must be rejected while the first is pending")
                var restart: Bool?
                let generation = manager.remoteSessions.generation
                let beginCount = Events.shared.all.filter { $0.hasPrefix("journal-begin:") }.count
                manager.run { restart = $0 }
                require(restart == false && manager.sbxrunning && manager.dsready,
                        "Prepare must reject while the prior sandbox worker is pending")
                require(manager.remoteSessions.generation == generation &&
                        Events.shared.all.filter { $0.hasPrefix("journal-begin:") }.count == beginCount,
                        "Rejected Prepare must not detach the session or start another journal")
                if scenario == "sandbox-journal" { manager.prepareAttemptID = "replacement" }
                stageProceed.signal()
            }
            let sandboxDeadline = Date().addingTimeInterval(3)
            while sandboxCompletion == nil && Date() < sandboxDeadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
            let expectSandbox = scenario != "sandbox-failure"
            require(sandboxCompletion == expectSandbox && manager.sbxready == expectSandbox && manager.sbxfailed != expectSandbox, "Sandbox result controls readiness")
            require(sandboxCompletions == 1 && !manager.sbxrunning, "Sandbox must complete once and clear running status")
            require(EagleKernelCacheOperation.tryRun { true } == true,
                    "Sandbox completion did not release kernelcache admission")
            let stageEvents = Events.shared.all
            require(stageEvents.filter { $0 == "sbx_escape" }.count == 1, "Only one sandbox worker may enter")
            require(!stageEvents.contains("journal-owner:replacement"), "Sandbox completion must keep its original attempt ID")
            require(stageEvents.contains("app-log:(sbx) sandbox callback"), "Sandbox log reaches Eagle")
            require(stageEvents.firstIndex(of: "sandboxOpening")! < stageEvents.firstIndex(of: "sbx_escape")!, "Sandbox checkpoint precedes native entry")
            require(stageEvents.last == (expectSandbox ? "completed" : "failed"), "Sandbox journal records actual result")
        }
    }
}
print("PASS: \(scenario)")
}
MainActor.assumeIsolated { runScenario() }
'''
disable_remote_call = "--disable-remotecall" in sys.argv[1:]
if disable_remote_call and len(sys.argv) > 2:
    raise SystemExit("--disable-remotecall only supports the no-session fixture")
with tempfile.TemporaryDirectory(prefix="eagle-prepare-cleanup-qa-") as directory:
    work = Path(directory)
    code = work / "main.swift"
    code.write_text(swift)
    binary = work / "verify"
    compile_args = ["xcrun", "swiftc", "-swift-version", "5"]
    if disable_remote_call:
        compile_args.extend(["-D", "DISABLE_REMOTECALL"])
    subprocess.run(compile_args + [str(code), "-o", str(binary)], check=True, timeout=55)
    scenarios = (["no-session"] if disable_remote_call else sys.argv[1:] or [
        "no-session", "success", "pending", "cleanup-failure", "kernel-failure",
        "invalid-primitive", "vfs-failure", "vfs-not-ready", "sandbox-failure",
        "unknown-engine", "kernel-stage", "lab-scope-rejected", "journal-ownership",
        "vfs-pending", "sandbox-pending", "sandbox-journal", "no-route",
        "sandbox-handoff", "sandbox-handoff-rejected",
        "admission-busy", "admission-file", "admission-vfs", "admission-sandbox",
        "cache-busy", "invalid-prepare-reservation",
        "lab-route-denied", "lab-lease-denied", "lab-journal-refused",
        "lab-admitted-order",
        "admission-remote", "admission-fresh", "admission-native", "admission-locked",
        "state-reset", "build-trimmed", "build-empty", "build-nil", "lab-journal",
        "journal-unavailable", "host-disappeared-cleanup",
        "host-disappeared-failed-cleanup", "host-disappeared-native",
        "host-disappeared-vfs", "host-disappeared-sandbox",
        "lease-reject", "lease-old-close-failure", "lease-bind-failure",
        "lease-finish-failure",
    ])
    for scenario in scenarios:
        subprocess.run([str(binary), scenario], check=True, timeout=15)
