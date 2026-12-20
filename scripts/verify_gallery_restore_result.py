#!/usr/bin/env python3
"""Exercise the production Gallery response gates without executing native effects.

Regression: the device log returned zero after verified Island restoration, but
the Apply-only bitmask gate treated it as failure and quarantined the session.
"""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

repo = Path(__file__).resolve().parents[1]
evaluators = []
for surface in ("Island", "Dock"):
    source = (repo / app_source_path(f"EagleAdapters/Access/Eagle{surface}GalleryExecutor.swift")).read_text()
    flag = "1" if surface == "Island" else "1 << 5"
    assert f"private let {surface.lower()}Flag: UInt32 = {flag}\n" in source
    start = source.index("        guard response.targetPID == response.springBoardPID else {")
    end_marker = "        guard let style else {" if surface == "Island" else "        guard style != nil || remote != nil || customID != nil else {"
    end = source.index(end_marker, start)
    body = source[start:end]
    assert body.count(f"clearVerified{surface}(springBoardPID: response.springBoardPID)") == 1
    evaluators.append(f"""
    func evaluate{surface}(
        _ response: Response,
        restoring: Bool,
        version: OperatingSystemVersion = .init(majorVersion: 18, minorVersion: 6, patchVersion: 2)
    ) -> Result {{
{body}
        return Result(succeeded: true, message: "apply admitted")
    }}
""")

swift = r'''
import Foundation
struct Response {
    var result: Int32
    var targetPID: Int32 = 219
    var springBoardPID: Int32 = 219
    var healthy = true
    var timedOut = false
    var error: String? = nil
}
struct Result { let succeeded: Bool; let message: String }
typealias IslandGalleryApplyResult = Result
typealias DockGalleryApplyResult = Result
enum EagleLocalization { static func text(en: String, es: String) -> String { en } }
@MainActor final class Manager {
    var locked = false
    func quarantineRemoteCall(reason: String) { locked = true }
}
@MainActor final class Harness {
    let manager = Manager()
    let islandFlag: UInt32 = 1
    let dockFlag: UInt32 = 1 << 5
    var restoredPID: Int32?
    func log(_ stage: String, _ detail: String) { _ = stage; _ = detail }
    func clearVerifiedIsland(springBoardPID: Int32? = nil) { restoredPID = springBoardPID }
    func clearVerifiedDock(springBoardPID: Int32? = nil) { restoredPID = springBoardPID }
    func failure(en: String, es: String, nativeResult: Int32? = nil) -> Result {
        _ = nativeResult
        return Result(succeeded: false, message: en)
    }
''' + "\n".join(evaluators) + r'''
}
struct Failure: Error { let message: String }
func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw Failure(message: message) }
}
@main struct Tests {
    @MainActor static func main() {
        do {
            var cases = 0
            for island in [true, false] {
                let expectedFlag: Int32 = island ? 1 : 32
                let otherFlag: Int32 = island ? 32 : 1
                for restoring in [true, false] {
                    for code: Int32 in [0, expectedFlag, otherFlag, expectedFlag | 64, -2, -7, -12, -17, -19, -20] {
                        let host = Harness()
                        let response = Response(result: code)
                        let result = island ? host.evaluateIsland(response, restoring: restoring)
                                            : host.evaluateDock(response, restoring: restoring)
                        let expected = restoring ? code == 0 : code >= 0 && (code & expectedFlag) != 0
                        try check(result.succeeded == expected, "Wrong result: island=\(island) restoring=\(restoring) code=\(code)")
                        try check(host.restoredPID == (restoring && expected ? 219 : nil), "Only successful restore clears verified state with its PID")
                        if expected { try check(!host.manager.locked, "Successful operation incorrectly safety locked") }
                        cases += 1
                    }
                    for defect in 0..<4 {
                        let host = Harness()
                        var response = Response(result: restoring ? 0 : expectedFlag)
                        switch defect {
                        case 0: response.springBoardPID = 220
                        case 1: response.healthy = false
                        case 2: response.timedOut = true
                        default: response.error = "transport failure"
                        }
                        let result = island ? host.evaluateIsland(response, restoring: restoring)
                                            : host.evaluateDock(response, restoring: restoring)
                        try check(!result.succeeded && host.manager.locked && host.restoredPID == nil, "Transport failure must precede result acceptance")
                        cases += 1
                    }
                }
            }
            let ios26 = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 1)
            let island26 = Harness().evaluateIsland(Response(result: 0), restoring: true, version: ios26)
            try check(island26.succeeded && island26.message.contains("SpringBoard reported"),
                      "iOS 26 Island Restore receipt must request a visible check")
            let dock26 = Harness().evaluateDock(Response(result: 0), restoring: true, version: ios26)
            try check(dock26.succeeded && dock26.message.contains("SpringBoard reported"),
                      "iOS 26 Dock Restore receipt must request a visible check")
            let uncertain = Harness()
            let uncertainResult = uncertain.evaluateDock(Response(result: -24), restoring: false, version: ios26)
            try check(!uncertainResult.succeeded && uncertain.manager.locked,
                      "iOS 26 uncertain Dock rollback must quarantine")
            print("PASS: \(cases) production Gallery result cases; zero-only restore, Apply flags, verified-state clearing and transport quarantine")
        } catch { print("FAIL: \(error)"); exit(1) }
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-gallery-restore-") as directory:
    work = Path(directory)
    source = work / "Tests.swift"
    source.write_text(swift)
    binary = work / "verify"
    subprocess.run(["swiftc", "-parse-as-library", "-swift-version", "5", "-strict-concurrency=complete", "-warnings-as-errors", str(source), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
