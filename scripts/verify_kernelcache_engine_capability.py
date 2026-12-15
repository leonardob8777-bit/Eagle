#!/usr/bin/env python3
"""Exercise selected-engine capture dispatch and DarkSword's original guard."""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
core = (ROOT / "EagleSources/EagleCore/Access/EaglePrepareEngine.swift").read_text()
manager = (ROOT / "EagleSources/classes/EagleAccessManager.swift").read_text()
fetch = (ROOT / "EagleSources/funcs/fetchkcache.swift").read_text()
adapter = (ROOT / "EagleSources/EagleAdapters/Access/EagleDarkSwordPrepareEngine.swift").read_text()

assert "var kernelCacheCapture: (any EagleKernelCacheCaptureAccess)? { get }" in core
assert "let kernelCacheCapture: (any EagleKernelCacheCaptureAccess)? = EagleDarkSwordKernelCacheCapture()" in adapter
assert "ds_is_ready(" not in fetch and "ds_get_our_proc(" not in fetch

capture = declaration(adapter, "func captureKernelCache(validatePublished:")
guard = capture[capture.index("guard ds_is_ready()"):capture.index("guard let kcpath")]
original = subprocess.check_output(
    ["git", "show", "d0758958:EagleSources/funcs/fetchkcache.swift"],
    cwd=ROOT, text=True,
)
original_guard = original[original.index("guard ds_is_ready()"):original.index("guard let kcpath")]
assert 'EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) exploit, self proc/task, or offsets not ready")' in guard
guard_for_comparison = guard.replace("return .failed", "return false").replace(
    "EaglePrepareDiagnosticBridge.shared.log", "globallogger.log"
)
assert "".join(guard_for_comparison.split()) == "".join(original_guard.split()), "DarkSword capture admission changed"
assert capture.index("vn_fileredirect(") < capture.index("EagleKernelCachePublication.publishWithReceipt(")

callsites = [
    "EagleSources/views/app/ContentView.swift",
    "EagleSources/views/app/settings/LaboratoryToolsView.swift",
    "EagleSources/views/new/EagleAccessView.swift",
]
for relative in callsites:
    source = (ROOT / relative).read_text()
    assert source.count("fetchkcache(capture: cacheCapture, reservation: cacheReservation,") == 1, relative
    assert source.count("validatePublished: { dlkcache() }") == (2 if "LaboratoryToolsView" in relative else 1), relative
    assert source.count("let cacheCapture = mgr.kernelCacheCapture") == 1, relative
    assert "mgr.hasOffsets = outcome == .loaded" in source, relative
    assert "outcome == .recoveryRequired" in source, relative

fixture = r'''
import Foundation

/* CACHE_GATE */
/* CAPTURE_RESULT */
/* CAPTURE_PROTOCOL */

protocol EaglePrepareEngine: Sendable {
    var kernelCacheCapture: (any EagleKernelCacheCaptureAccess)? { get }
}
extension EaglePrepareEngine {
    /* DEFAULT_CAPABILITY */
}

final class CaptureSpy: @unchecked Sendable, EagleKernelCacheCaptureAccess {
    private let lock = NSLock()
    private var calls = 0
    func captureKernelCache(validatePublished: () -> Bool) -> EagleKernelCacheCaptureResult {
        lock.lock()
        calls += 1
        lock.unlock()
        return validatePublished() ? .loaded : .failed
    }
    var count: Int { lock.lock(); defer { lock.unlock() }; return calls }
}
struct NoCaptureEngine: EaglePrepareEngine {}
struct CapturingEngine: EaglePrepareEngine {
    let kernelCacheCapture: (any EagleKernelCacheCaptureAccess)?
}
struct RecoveryCapture: EagleKernelCacheCaptureAccess {
    func captureKernelCache(validatePublished: () -> Bool) -> EagleKernelCacheCaptureResult {
        _ = validatePublished()
        return .recoveryRequired
    }
}
var clearedPreferences = 0
func eagle_clear_cached_kernelcache_preferences() { clearedPreferences += 1 }

@MainActor final class EagleAccessManager {
    private var prepareEngine: any EaglePrepareEngine = NoCaptureEngine()
    private var prepareEngineGeneration = UUID()
    var dsready = false
    /* MANAGER_CAPABILITY */
    /* INSTALL_ENGINE */
}

/* FETCH_WRAPPER */

var nativeReady = true
var ourProc: UInt64 = 1
var ourTask: UInt64 = 1
var off_proc_p_fd: UInt64 = 1
var off_filedesc_fd_ofiles: UInt64 = 1
var off_fileproc_fp_glob: UInt64 = 1
var off_fileglob_fg_data: UInt64 = 1
var off_vnode_v_data: UInt64 = 1
var off_namecache_nc_vp: UInt64 = 1
var off_namecache_nc_child_tqe_next: UInt64 = 1
func ds_is_ready() -> Bool { nativeReady }
func ds_get_our_proc() -> UInt64 { ourProc }
func ds_get_our_task() -> UInt64 { ourTask }
struct Logger { func log(_ message: String) {} }
let globallogger = Logger()
func productionGuard() -> Bool {
    /* DARKSWORD_GUARD */
    return true
}

@main struct Checks {
    @MainActor static func main() {
        let manager = EagleAccessManager()
        let spy = CaptureSpy()
        let token = EagleKernelCacheOperation.tryBegin()!
        precondition(fetchkcache(capture: manager.kernelCacheCapture, reservation: token,
                                validatePublished: { fatalError("Unexpected validation") }) == .failed)
        manager.dsready = true
        precondition(manager.kernelCacheCapture == nil, "An engine without capture fell back to DarkSword")
        precondition(fetchkcache(capture: manager.kernelCacheCapture, reservation: token,
                                validatePublished: { fatalError("Unexpected validation") }) == .failed)

        manager.installPrepareEngine(CapturingEngine(kernelCacheCapture: spy))
        precondition(manager.kernelCacheCapture == nil, "Unprepared engine exposed capture")
        manager.dsready = true
        let selected = manager.kernelCacheCapture
        precondition(selected != nil)
        precondition(fetchkcache(capture: selected, reservation: UUID(),
                                validatePublished: { fatalError("Unexpected validation") }) == .failed)
        precondition(spy.count == 0, "Unowned capture entered the engine")
        var validated = 0
        precondition(fetchkcache(capture: selected, reservation: token,
                                validatePublished: { validated += 1; return true }) == .loaded)
        precondition(spy.count == 1)
        precondition(validated == 1)
        precondition(clearedPreferences == 0)
        precondition(fetchkcache(capture: RecoveryCapture(), reservation: token,
                                validatePublished: { return true }) == .recoveryRequired)
        precondition(clearedPreferences == 1,
                     "A recovery-required capture left cached offsets in preferences")
        EagleKernelCacheOperation.finish(token)
        precondition(fetchkcache(capture: selected, reservation: token,
                                validatePublished: { fatalError("Unexpected validation") }) == .failed)
        precondition(spy.count == 1, "Capture ran after reservation ended")

        func resetNative() {
            nativeReady = true; ourProc = 1; ourTask = 1
            off_proc_p_fd = 1; off_filedesc_fd_ofiles = 1
            off_fileproc_fp_glob = 1; off_fileglob_fg_data = 1
            off_vnode_v_data = 1; off_namecache_nc_vp = 1
            off_namecache_nc_child_tqe_next = 1
        }
        let rejected: [() -> Void] = [
            { nativeReady = false }, { ourProc = 0 }, { ourTask = 0 },
            { off_proc_p_fd = 0 }, { off_filedesc_fd_ofiles = 0 },
            { off_fileproc_fp_glob = 0 }, { off_fileglob_fg_data = 0 },
            { off_vnode_v_data = 0 }, { off_namecache_nc_vp = 0 },
            { off_namecache_nc_child_tqe_next = 0 },
        ]
        for deny in rejected {
            resetNative()
            deny()
            precondition(!productionGuard(), "DarkSword accepted a missing prerequisite")
        }
        resetNative()
        precondition(productionGuard())
        print("PASS: optional capture fails closed, requires a live reservation, and preserves 10 DarkSword readiness checks")
    }
}
'''

fixture = fixture.replace("/* CACHE_GATE */", declaration(fetch, "nonisolated enum EagleKernelCacheOperation"))
fixture = fixture.replace("/* CAPTURE_RESULT */", declaration(core, "nonisolated enum EagleKernelCacheCaptureResult"))
fixture = fixture.replace("/* CAPTURE_PROTOCOL */", declaration(core, "nonisolated protocol EagleKernelCacheCaptureAccess:"))
fixture = fixture.replace("/* DEFAULT_CAPABILITY */", declaration(core, "nonisolated var kernelCacheCapture:"))
fixture = fixture.replace("/* MANAGER_CAPABILITY */", declaration(manager, "var kernelCacheCapture:"))
fixture = fixture.replace("/* INSTALL_ENGINE */", declaration(manager, "func installPrepareEngine("))
fixture = fixture.replace("/* FETCH_WRAPPER */", declaration(fetch, "func fetchkcache(capture:"))
fixture = fixture.replace("/* DARKSWORD_GUARD */", guard_for_comparison)

with tempfile.TemporaryDirectory(prefix="eagle-kcache-capability-") as directory:
    source = Path(directory) / "Checks.swift"
    binary = Path(directory) / "checks"
    source.write_text(fixture)
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library",
                    str(source), "-o", str(binary)], cwd=ROOT, check=True, timeout=60)
    subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=10)
