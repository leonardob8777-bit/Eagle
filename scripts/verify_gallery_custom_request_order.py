#!/usr/bin/env python3
"""Exercise production custom-media request tickets using in-memory fakes only.

The real applyCustom methods and MainActor gate are compiled. Frame work and
the private run boundary are controlled fakes; no renderer, provider, engine,
device, source media, UI instance or network is invoked.
"""
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]


def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    cursor, depth = source.index("{", start) + 1, 1
    while depth:
        assert cursor < len(source), marker
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


def main() -> None:
    dock = (ROOT / "EagleSources/EagleAdapters/Access/EagleDockGalleryExecutor.swift").read_text()
    island = (ROOT / "EagleSources/EagleAdapters/Access/EagleIslandGalleryExecutor.swift").read_text()
    gate = declaration(island, "struct EagleGalleryOperationGate")
    for source in (dock, island):
        custom = declaration(source, "func applyCustom(")
        run = declaration(source, "private func run(")
        assert custom.index("operationGate.beginPreparation()") < custom.index("try await EagleCustomMediaFrameRenderer.prepare")
        assert "preparedGeneration: preparedGeneration" in custom
        assert "guard operationGate.begin(preparedGeneration: preparedGeneration) else" in run
        assert run.index("operationGate.begin(") < run.index("defer { operationGate.end() }")
        assert "operationGate.end()" not in custom, "Preparation failure must not release another run"
    code = PREFIX + "\n@MainActor\n" + gate + HARNESS
    definitions = [
        ("DockHost", dock, "DockGalleryApplyResult", "style: EagleDockGalleryBuiltInTheme?, remote: EagleDockGalleryTheme?, directory: URL?, custom: EagleCustomMediaFramePackage?, customID: UUID?, intensity: Double, restoring: Bool, preparedGeneration: UInt64? = nil"),
        ("IslandHost", island, "IslandGalleryApplyResult", "style: IslandGalleryStyle?, restoring: Bool, custom: EagleCustomMediaFramePackage?, customID: UUID?, shadowIntensity: Double, preparedGeneration: UInt64? = nil"),
    ]
    for name, source, result, parameters in definitions:
        code += f"\n@MainActor final class {name}: Harness, Executor {{\nvar state: Harness {{ self }}\n"
        code += declaration(source, "func applyCustom(")
        code += f"\nfunc run({parameters}) async -> {result} {{ await fakeRun(customID!, preparedGeneration: preparedGeneration) }}\n}}\n"
    code += CHECKS.replace("precondition(", "require(")
    with tempfile.TemporaryDirectory(prefix="eagle-custom-request-order-") as temporary:
        work = Path(temporary)
        fixture = work / "Checks.swift"
        fixture.write_text(code)
        for name, flags in (("debug", ["-Onone"]), ("release", ["-O"])):
            binary = work / name
            subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
                            "-warnings-as-errors", "-parse-as-library", *flags,
                            str(fixture), "-o", str(binary)], check=True, timeout=60)
            subprocess.run([str(binary)], check=True, timeout=20)


PREFIX = r'''
import Foundation
enum Surface: Sendable { case dock, island }
struct EagleCustomMediaAsset: Sendable { let id = UUID(); let surface: Surface }
final class EagleCustomMediaFramePackage: Sendable { let id: UUID; init(_ id: UUID) { self.id = id } }
struct Outcome: Sendable { let succeeded: Bool; let message: String }
typealias DockGalleryApplyResult = Outcome
typealias IslandGalleryApplyResult = Outcome
enum IslandGalleryStyle { case singularityLive }
enum EagleDockGalleryBuiltInTheme {}
enum EagleDockGalleryTheme {}
@MainActor enum Policy { static var allowed = true }
struct Support { let allowsPrepare: Bool }
@MainActor func eagleSupportAssessment() -> Support { Support(allowsPrepare: Policy.allowed) }
func devicemachine() -> String { "local-fixture" }
@MainActor enum EagleSpringBoardEffectIdentity {
    static func supportsRenderer(_ version: OperatingSystemVersion, surface: Surface, modelIdentifier: String) -> Bool { Policy.allowed }
}
struct EagleDynamicIslandCompatibility { static let current = Self(); let modelIdentifier = "local-fixture" }
@MainActor final class Manager { var preparedSpringBoardAuraAccess: Int? = 1 }
@MainActor final class EagleCustomMediaLibrary {
    static let shared = EagleCustomMediaLibrary()
    func verifiedMediaURL(for asset: EagleCustomMediaAsset) throws -> URL { URL(fileURLWithPath: "/inert-source") }
}
enum InjectedFailure: Error { case preparation }
@MainActor enum EagleCustomMediaFrameRenderer {
    static var pending: [UUID: CheckedContinuation<EagleCustomMediaFramePackage, any Error>] = [:]
    static var calls: [UUID] = []
    static func reset() { precondition(pending.isEmpty); calls = []; Policy.allowed = true }
    static func prepare(asset: EagleCustomMediaAsset, source: URL) async throws -> EagleCustomMediaFramePackage {
        calls.append(asset.id)
        return try await withCheckedThrowingContinuation { pending[asset.id] = $0 }
    }
    static func complete(_ asset: EagleCustomMediaAsset, fail: Bool = false) {
        let continuation = pending.removeValue(forKey: asset.id)!
        if fail { continuation.resume(throwing: InjectedFailure.preparation) }
        else { continuation.resume(returning: EagleCustomMediaFramePackage(asset.id)) }
    }
}
'''

HARNESS = r'''
@MainActor func require(_ condition: Bool, _ message: String = "Gallery request contract failed") {
    precondition(condition, message)
}
@MainActor protocol Executor: AnyObject {
    var state: Harness { get }
    func applyCustom(_ asset: EagleCustomMediaAsset) async -> Outcome
}
@MainActor class Harness {
    let manager = Manager()
    var operationGate = EagleGalleryOperationGate()
    var applied: [UUID] = []
    var pauseBeforeGate: Set<UUID> = []
    var entryWaits: [UUID: CheckedContinuation<Void, Never>] = [:]
    var holdNative: Set<UUID> = []
    var nativeWaits: [UUID: CheckedContinuation<Void, Never>] = [:]
    var active = 0, maximumActive = 0
    func failure(en: String, es: String) -> Outcome { Outcome(succeeded: false, message: en) }
    func fakeRun(_ id: UUID, preparedGeneration: UInt64?) async -> Outcome {
        if pauseBeforeGate.contains(id) {
            await withCheckedContinuation { entryWaits[id] = $0 }
        }
        // This is the production gate method, with the same ticket forwarded
        // by the production applyCustom. No public/native API exists here.
        guard operationGate.begin(preparedGeneration: preparedGeneration) else { return failure(en: "busy or stale", es: "busy or stale") }
        active += 1; maximumActive = max(maximumActive, active)
        defer { active -= 1; operationGate.end() }
        applied.append(id)
        if holdNative.contains(id) {
            await withCheckedContinuation { nativeWaits[id] = $0 }
        }
        return Outcome(succeeded: true, message: "fake run")
    }
    func releaseEntry(_ id: UUID) { entryWaits.removeValue(forKey: id)!.resume() }
    func releaseNative(_ id: UUID) { nativeWaits.removeValue(forKey: id)!.resume() }
}
@MainActor func waitFor(_ condition: () -> Bool) async {
    for _ in 0..<2000 { if condition() { return }; await Task.yield() }
    fatalError("Controlled suspension was not reached")
}
@MainActor func start(_ executor: any Executor, _ asset: EagleCustomMediaAsset) async -> Task<Outcome, Never> {
    let task = Task { await executor.applyCustom(asset) }
    await waitFor { EagleCustomMediaFrameRenderer.pending[asset.id] != nil }
    return task
}
@MainActor func finished(_ state: Harness) {
    precondition(EagleCustomMediaFrameRenderer.pending.isEmpty && state.entryWaits.isEmpty && state.nativeWaits.isEmpty)
    precondition(!state.operationGate.isRunning && state.active == 0 && state.maximumActive <= 1)
}
@MainActor final class Caller {
    var task: Task<Outcome, Never>?
    func start(_ executor: any Executor, asset: EagleCustomMediaAsset) {
        task = Task { await executor.applyCustom(asset) }
    }
}
'''

CHECKS = r'''
@MainActor func scenarios(_ make: () -> any Executor, surface: Surface) async -> Int {
    var count = 0
    for reverse in [false, true] {
        EagleCustomMediaFrameRenderer.reset(); let executor = make(), state = executor.state
        let a = EagleCustomMediaAsset(surface: surface), b = EagleCustomMediaAsset(surface: surface)
        let first = await start(executor, a), second = await start(executor, b)
        if reverse { EagleCustomMediaFrameRenderer.complete(b); _ = await second.value; EagleCustomMediaFrameRenderer.complete(a) }
        else { EagleCustomMediaFrameRenderer.complete(a); _ = await first.value; EagleCustomMediaFrameRenderer.complete(b) }
        let old = await first.value, newer = await second.value
        precondition(!old.succeeded && newer.succeeded && state.applied == [b.id]); finished(state); count += 1
    }
    for order in [[0,1,2],[0,2,1],[1,0,2],[1,2,0],[2,0,1],[2,1,0]] {
        EagleCustomMediaFrameRenderer.reset(); let executor = make(), state = executor.state
        let assets = (0..<3).map { _ in EagleCustomMediaAsset(surface: surface) }
        var tasks: [Task<Outcome, Never>] = []
        for asset in assets { tasks.append(await start(executor, asset)) }
        for index in order { EagleCustomMediaFrameRenderer.complete(assets[index]); _ = await tasks[index].value }
        let firstResult = await tasks[0].value, secondResult = await tasks[1].value, lastResult = await tasks[2].value
        precondition(!firstResult.succeeded && !secondResult.succeeded && lastResult.succeeded)
        precondition(state.applied == [assets[2].id]); finished(state); count += 1
    }
    for failOld in [false, true] {
        EagleCustomMediaFrameRenderer.reset(); let executor = make(), state = executor.state
        let a = EagleCustomMediaAsset(surface: surface), b = EagleCustomMediaAsset(surface: surface)
        let first = await start(executor, a), second = await start(executor, b)
        if failOld {
            state.holdNative.insert(b.id); EagleCustomMediaFrameRenderer.complete(b)
            await waitFor { state.nativeWaits[b.id] != nil }
            let generation = state.operationGate.generation
            EagleCustomMediaFrameRenderer.complete(a, fail: true); precondition(!(await first.value).succeeded)
            precondition(state.operationGate.isRunning && state.operationGate.generation == generation && state.active == 1)
            state.releaseNative(b.id); precondition((await second.value).succeeded && state.applied == [b.id])
        } else {
            EagleCustomMediaFrameRenderer.complete(b, fail: true); precondition(!(await second.value).succeeded)
            EagleCustomMediaFrameRenderer.complete(a); precondition(!(await first.value).succeeded && state.applied.isEmpty)
        }
        finished(state); count += 1
    }
    EagleCustomMediaFrameRenderer.reset()
    do {
        let executor = make(), state = executor.state
        let a = EagleCustomMediaAsset(surface: surface), b = EagleCustomMediaAsset(surface: surface)
        state.pauseBeforeGate.insert(a.id)
        let first = await start(executor, a); EagleCustomMediaFrameRenderer.complete(a)
        await waitFor { state.entryWaits[a.id] != nil }
        let second = await start(executor, b)
        state.releaseEntry(a.id); precondition(!(await first.value).succeeded && state.applied.isEmpty)
        EagleCustomMediaFrameRenderer.complete(b); precondition((await second.value).succeeded && state.applied == [b.id])
        finished(state); count += 1
    }
    EagleCustomMediaFrameRenderer.reset()
    do {
        let executor = make(), state = executor.state
        let a = EagleCustomMediaAsset(surface: surface), b = EagleCustomMediaAsset(surface: surface)
        state.holdNative.insert(a.id)
        let first = await start(executor, a); EagleCustomMediaFrameRenderer.complete(a)
        await waitFor { state.nativeWaits[a.id] != nil }
        let generation = state.operationGate.generation, calls = EagleCustomMediaFrameRenderer.calls
        let blocked = await executor.applyCustom(b)
        precondition(!blocked.succeeded && state.operationGate.generation == generation && EagleCustomMediaFrameRenderer.calls == calls && state.active == 1)
        state.releaseNative(a.id); precondition((await first.value).succeeded)
        let recovery = await start(executor, b); EagleCustomMediaFrameRenderer.complete(b)
        precondition((await recovery.value).succeeded && state.applied == [a.id,b.id]); finished(state); count += 1
    }
    EagleCustomMediaFrameRenderer.reset()
    do {
        let executor = make(), state = executor.state
        let a = EagleCustomMediaAsset(surface: surface), b = EagleCustomMediaAsset(surface: surface)
        let first = await start(executor, a); let generation = state.operationGate.generation
        let canceled = Task { await executor.applyCustom(b) }; canceled.cancel()
        precondition(!(await canceled.value).succeeded && state.operationGate.generation == generation && EagleCustomMediaFrameRenderer.pending[b.id] == nil)
        EagleCustomMediaFrameRenderer.complete(a); precondition((await first.value).succeeded); finished(state); count += 1
    }
    EagleCustomMediaFrameRenderer.reset()
    do {
        let executor = make(), state = executor.state
        let a = EagleCustomMediaAsset(surface: surface), b = EagleCustomMediaAsset(surface: surface)
        let first = await start(executor, a); first.cancel()
        let second = await start(executor, b)
        EagleCustomMediaFrameRenderer.complete(a); precondition(!(await first.value).succeeded)
        EagleCustomMediaFrameRenderer.complete(b); precondition((await second.value).succeeded && state.applied == [b.id])
        finished(state); count += 1
    }
    EagleCustomMediaFrameRenderer.reset()
    do {
        let executor = make(), state = executor.state
        let wrong = EagleCustomMediaAsset(surface: surface == .dock ? .island : .dock)
        let generation = state.operationGate.generation
        precondition(!(await executor.applyCustom(wrong)).succeeded && state.operationGate.generation == generation)
        state.manager.preparedSpringBoardAuraAccess = nil; Policy.allowed = false
        precondition(!(await executor.applyCustom(EagleCustomMediaAsset(surface: surface))).succeeded)
        precondition(state.operationGate.generation == generation && EagleCustomMediaFrameRenderer.calls.isEmpty)
        Policy.allowed = true; finished(state); count += 1
    }
    EagleCustomMediaFrameRenderer.reset()
    do {
        let executor = make(), state = executor.state
        let a = EagleCustomMediaAsset(surface: surface), b = EagleCustomMediaAsset(surface: surface)
        var caller: Caller? = Caller(); weak var weakCaller = caller
        caller!.start(executor, asset: a); let old = caller!.task!
        await waitFor { EagleCustomMediaFrameRenderer.pending[a.id] != nil }
        caller = nil; precondition(weakCaller == nil); weakCaller = nil
        let newer = await start(executor, b)
        EagleCustomMediaFrameRenderer.complete(a); precondition(!(await old.value).succeeded)
        EagleCustomMediaFrameRenderer.complete(b); precondition((await newer.value).succeeded && state.applied == [b.id])
        finished(state); count += 1
    }
    return count
}
@main struct Checks {
    @MainActor static func main() async {
        var gate = EagleGalleryOperationGate()
        let a = gate.beginPreparation()!, b = gate.beginPreparation()!
        precondition(!gate.begin(preparedGeneration: a) && gate.begin(preparedGeneration: b))
        let running = gate.generation
        precondition(gate.beginPreparation() == nil && gate.generation == running)
        gate.end(); precondition(!gate.begin(preparedGeneration: b))
        let pending = gate.beginPreparation()!
        precondition(gate.begin()); gate.end(); precondition(!gate.isCurrent(pending) && !gate.begin(preparedGeneration: pending))
        let dock = await scenarios({ DockHost() }, surface: .dock)
        let island = await scenarios({ IslandHost() }, surface: .island)
        print("PASS: \(dock+island+1) custom request scenarios; latest ticket, out-of-order/three requests/error/cancel/busy/disappeared caller, atomic run gate and recovery")
        print("Actual Swift applyCustom and Gate only; frame/run boundaries are fakes, no native overlap or reboot claim")
    }
}
'''


if __name__ == "__main__":
    main()
