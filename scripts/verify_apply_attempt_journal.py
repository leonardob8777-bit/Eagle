#!/usr/bin/env python3
"""Exercise the production Apply history across instances, failures and boots."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]

TEST = r'''
import Foundation

@main struct Checks {
    @MainActor static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let url = root.appendingPathComponent("private/attempts.json")
        let first = EagleApplyAttemptJournal(fileURL: url, currentBoot: { "boot-A" })
        precondition(first.diagnosticText() == "Apply checkpoints: none")
        let uuid = "00000000-0000-4000-8000-000000000001"
        func begin(_ journal: EagleApplyAttemptJournal, _ theme: String) -> String? {
            journal.begin(action: .apply, media: .remoteLive, appBuild: "147",
                          executableUUID: uuid, machine: "iPhone19,7", systemBuild: "24A446",
                          themeID: theme, themeVersion: 2)
        }
        let a = begin(first, "storm-over-grass")!
        first.mark(a, phase: .assetsVerified, engine: .lara, frames: 17,
                   frameDigests: String(repeating: "a", count: 64 * 17), duration: 17.0 / 6)
        first.mark(a, phase: .nativeCall)
        let before = try Data(contentsOf: url)
        let restarted = EagleApplyAttemptJournal(fileURL: url, currentBoot: { "boot-B" })
        let report = restarted.diagnosticText()
        precondition(report.contains("unfinished across a boot change"))
        precondition(report.contains("phase: nativeCall engine=lara frames=17"))
        precondition(report.contains("theme: storm-over-grass version=2"))
        precondition(report.contains("device/build: iPhone19,7 / 24A446"))
        precondition(report.contains(uuid) && report.contains("durationMs=2833"))
        precondition(report.contains("pixels=1146x318") && !report.contains("receiptSummary=none"))
        precondition((try? Data(contentsOf: url)) == before)
        let b = begin(restarted, "second")!
        restarted.mark(b, phase: .nativeReturned, engine: .lara, nativeResult: -21)
        restarted.finish(b, succeeded: false)
        restarted.mark(b, phase: .verified)
        restarted.finish(b, succeeded: true)
        let after = restarted.diagnosticText()
        precondition(after.contains("attempt: \(a)") && after.contains("attempt: \(b)"))
        precondition(after.contains("phase: nativeReturned") && after.contains("native result: -21"))
        precondition(after.contains("outcome: returned; verified=false"))
        let c = begin(restarted, "third")!
        restarted.mark("unknown", phase: .nativeReturned, nativeResult: 999)
        restarted.mark(c, phase: .nativeReturned, nativeResult: 32, pidMatched: true)
        restarted.finish(c, succeeded: true)
        precondition(restarted.diagnosticText().contains("phase: verified"))
        precondition(!restarted.diagnosticText().contains("999"))
        let island = restarted.begin(action: .apply, media: .remoteLive, appBuild: "147",
                                     executableUUID: uuid, machine: "iPhone19,7", systemBuild: "24A446",
                                     themeID: "island-test", surface: .islandGallery)!
        restarted.mark(island, phase: .assetsVerified, engine: .lara, frames: 17,
                       frameDigests: String(repeating: "b", count: 64 * 17), duration: 17.0 / 6)
        restarted.mark(island, phase: .nativeCall)
        precondition(restarted.diagnosticText().contains("surface: islandGallery action=apply"))
        precondition(restarted.diagnosticText().contains("pixels=1200x500"))
        precondition(restarted.diagnosticText().contains("surface: dockGallery action=apply"))
        let aura = restarted.begin(action: .apply, media: .builtIn, appBuild: "148",
                                   executableUUID: uuid, machine: "iPhone19,7", systemBuild: "24A446",
                                   themeID: "aura-4-flags-1", surface: .auraStudio)!
        restarted.mark(aura, phase: .requestAdmitted, engine: .lara)
        restarted.mark(aura, phase: .nativeCall)
        restarted.mark(aura, phase: .nativeReturned, nativeResult: -21)
        restarted.finish(aura, succeeded: false)
        precondition(restarted.diagnosticText().contains("surface: auraStudio action=apply"))
        precondition(restarted.diagnosticText().contains("theme: aura-4-flags-1"))
        print("PASS: actual Apply history persists before native handoff; restart/boot and theme/receipt identity; independent attempt tokens and failure boundary retained")

        for i in 0..<20 { let id = begin(restarted, "bounded-\(i)"); restarted.finish(id, succeeded: true) }
        let bounded = restarted.diagnosticText()
        precondition(bounded.contains("last 8;") && !bounded.contains("storm-over-grass"))
        precondition((try? Data(contentsOf: url).count).map { $0 <= 16 * 1024 } == true)
        let badURL = root.appendingPathComponent("bad.json")
        let bad = Data("{broken".utf8)
        try bad.write(to: badURL)
        let invalid = EagleApplyAttemptJournal(fileURL: badURL, currentBoot: { "unknown" })
        precondition(begin(invalid, "ignored") == nil)
        precondition(invalid.diagnosticText().contains("unavailable"))
        precondition((try? Data(contentsOf: badURL)) == bad)
        let largeURL = root.appendingPathComponent("large.json")
        try Data(repeating: 65, count: 16 * 1024 + 1).write(to: largeURL)
        precondition(begin(EagleApplyAttemptJournal(fileURL: largeURL, currentBoot: { "boot-A" }), "x") == nil)
        let linkedURL = root.appendingPathComponent("linked.json")
        try FileManager.default.createSymbolicLink(at: linkedURL, withDestinationURL: url)
        precondition(begin(EagleApplyAttemptJournal(fileURL: linkedURL, currentBoot: { "boot-A" }), "x") == nil)
        let danglingURL = root.appendingPathComponent("dangling.json")
        try FileManager.default.createSymbolicLink(at: danglingURL, withDestinationURL: root.appendingPathComponent("absent"))
        precondition(begin(EagleApplyAttemptJournal(fileURL: danglingURL, currentBoot: { "boot-A" }), "x") == nil)
        precondition((try? FileManager.default.destinationOfSymbolicLink(atPath: danglingURL.path)) == root.appendingPathComponent("absent").path)
        let hardURL = root.appendingPathComponent("hard.json")
        try FileManager.default.linkItem(at: url, to: hardURL)
        precondition(begin(restarted, "hardlink") == nil)
        try FileManager.default.removeItem(at: hardURL)
        let unavailable = EagleApplyAttemptJournal(fileURL: nil, currentBoot: { "unknown" })
        precondition(begin(unavailable, "x") == nil)
        unavailable.mark(nil, phase: .nativeCall)
        unavailable.finish(nil, succeeded: false)
        print("PASS: bounded last8/16KiB; corrupt/oversized/linked/unavailable journals preserve prior evidence and do not throw or request a retry")
    }
}
'''


def main():
    with tempfile.TemporaryDirectory(prefix="eagle-apply-journal-") as directory:
        work = Path(directory)
        test = work / "Checks.swift"
        test.write_text(TEST)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "EagleSources/EagleCore/Access/EaglePrepareAttemptJournal.swift"),
            str(ROOT / "EagleSources/EagleCore/Diagnostics/EagleApplyAttemptJournal.swift"),
            str(test), "-o", str(binary),
        ], check=True, timeout=60)
        subprocess.run([str(binary), str(work)], check=True, timeout=15)


if __name__ == "__main__":
    main()
