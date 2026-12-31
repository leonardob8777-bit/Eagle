#!/usr/bin/env python3
"""Exercise the production Gallery operation gate with a suspended custom Apply."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
island = (root / app_source_path("EagleAdapters/Access/EagleIslandGalleryExecutor.swift")).read_text()
dock = (root / app_source_path("EagleAdapters/Access/EagleDockGalleryExecutor.swift")).read_text()
gate = declaration(island, "@MainActor\nstruct EagleGalleryOperationGate")

for name, source in [("Island", island), ("Dock", dock)]:
    custom = source[source.index("    func applyCustom("):source.index("    func restore()")]
    run = source[source.index("    private func run("):]
    snapshot = custom.index("guard let preparedGeneration = operationGate.beginPreparation()")
    prepared = custom.index("EagleCustomMediaFrameRenderer.prepare(")
    stale_guard = custom.index("operationGate.isCurrent(preparedGeneration)")
    run_call = custom.index("return await run(")
    assert snapshot < prepared < stale_guard < run_call, f"{name}: stale preparation may apply"
    assert "!Task.isCancelled" in custom[prepared:stale_guard], f"{name}: canceled preparation may apply"
    assert run.index("guard operationGate.begin(preparedGeneration: preparedGeneration)") < run.index("await "), f"{name}: native work began before gate"
    assert "defer { operationGate.end() }" in run, f"{name}: gate is not released"
    call = custom[run_call:custom.index("} catch {", run_call)].lower()
    assert "intensity: 0" in call and "intensity: 0." not in call, f"{name}: the user's own media gets a shadow"

fixture = """import Foundation

""" + gate + """

@MainActor final class Pause {
    private var entered = false
    private var enteredContinuation: CheckedContinuation<Void, Never>?
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    func wait() async {
        entered = true
        enteredContinuation?.resume()
        enteredContinuation = nil
        await withCheckedContinuation { releaseContinuation = $0 }
    }

    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { enteredContinuation = $0 }
    }

    func release() {
        precondition(releaseContinuation != nil)
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

@MainActor final class GalleryFixture {
    var gate = EagleGalleryOperationGate()
    var actions: [String] = []

    func custom(after prepare: @MainActor () async -> Void) async -> Bool {
        let preparedGeneration = gate.generation
        await prepare()
        guard gate.isCurrent(preparedGeneration), gate.begin() else { return false }
        defer { gate.end() }
        actions.append("apply")
        return true
    }

    func restore() -> Bool {
        guard gate.begin() else { return false }
        defer { gate.end() }
        actions.append("restore")
        return true
    }
}

@main enum Checks {
    @MainActor static func main() async {
        for surface in ["Island", "Dock"] {
            let fixture = GalleryFixture()
            let pause = Pause()
            let oldApply = Task { await fixture.custom(after: { await pause.wait() }) }
            await pause.waitUntilEntered()
            precondition(fixture.restore(), "\\(surface): Restore could not run during preparation")
            pause.release()
            let didApply = await oldApply.value
            precondition(!didApply, "\\(surface): old Apply ran after Restore")
            precondition(fixture.actions == ["restore"], "\\(surface): action order was inverted")

            let freshApplied = await fixture.custom(after: {})
            precondition(freshApplied, "\\(surface): fresh Apply was blocked")
            precondition(fixture.actions == ["restore", "apply"])
            precondition(fixture.gate.begin())
            precondition(!fixture.gate.begin(), "\\(surface): concurrent native operation was admitted")
            fixture.gate.end()
            precondition(fixture.restore(), "\\(surface): Restore was not reversible")
        }
        print("PASS: Island/Dock stale Custom Apply cannot follow Restore; fresh Apply and Restore remain available")
    }
}
"""

with tempfile.TemporaryDirectory(prefix="eagle-media-apply-order-") as scratch:
    source = Path(scratch) / "ApplyOrder.swift"
    binary = Path(scratch) / "check"
    source.write_text(fixture)
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(source), "-o", str(binary),
    ], check=True, timeout=90)
    subprocess.run([str(binary)], check=True, timeout=30)
