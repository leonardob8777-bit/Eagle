#!/usr/bin/env python3
"""Exercise Guardian and Undo target paths before a privileged Styles writer."""

from pathlib import Path
import subprocess
import sys
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
STYLES = (ROOT / app_source_path("views/styles/CompleteStylesView.swift")).read_text()
SYSTEM = (ROOT / app_source_path("views/system/EagleSystemView.swift")).read_text()


def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    index = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[index] == "{") - (source[index] == "}")
        index += 1
    return source[start:index]


guardian = "\n".join(declaration(SYSTEM, marker) for marker in (
    "enum EagleGuardianError:",
    "struct EagleGuardianManifestEntry:",
    "struct EagleGuardianCheckpoint:",
    "enum EagleIntegrity {",
))
passcode_restore = declaration(STYLES, "    static func restoreSnapshot(_ files:")
assert passcode_restore.index("files.allSatisfy({ currentTargets.contains($0.path) })") < passcode_restore.index("rearmReleasedOriginalsIfNeeded(currentTargets: currentTargets)") < passcode_restore.index("journal.markActive()") < passcode_restore.index("EagleAccessManager.shared.overwriteFile")
passcode_restore = passcode_restore.replace(
    "EagleStylePasscodeMutationJournal.shared", "Fixture.journal"
)
card_restore = declaration(STYLES, "    static func restoreSnapshot(_ file:")
card_target = declaration(STYLES, "    private static func cardTarget(forSnapshotPath")
assert "EagleAccessManager.shared.overwriteFile(target: file.path" in passcode_restore
assert "verifiedWrite(file.data, to: file.path)" in card_restore

swift = r'''
import CryptoKit
import Foundation

enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
}
enum CompleteStyleComponent: String {
    case passcode, card
    var title: String { rawValue }
}
enum CompleteStyleEngineError: Error {
    case undoPreparationFailed(String)
    case undoWriteFailed(String)
    case passcodeVerificationFailed
    case passcodeUnavailable
    case unsafeRecoveryTarget
    case passcodeSafetyRecordFailed
}
enum Fixture {
    static let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    static let journal = EagleStylePasscodeMutationJournal(
        directory: root.appendingPathComponent("EagleCompleteStyles", isDirectory: true)
    )
    static let allowedPasscode = root.appendingPathComponent("TelephonyUI-15/other-0.png")
    static let roguePasscode = root.appendingPathComponent("rogue-0.png")
    static let allowedCard = root.appendingPathComponent("Cards/wallet.pkpass/cardBackground@2x.png")
    static let rogueCard = root.appendingPathComponent("rogue-cardBackground@2x.png")
    static var attempted: [String] = []
    static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { print("FAIL: \(message)"); exit(1) }
    }
}
final class EagleAccessManager {
    static let shared = EagleAccessManager()
    func overwriteFile(target: String, data: Data) -> (ok: Bool, message: String) {
        Fixture.attempted.append(target)
        do {
            try data.write(to: URL(fileURLWithPath: target))
            return (true, "ok")
        } catch {
            return (false, error.localizedDescription)
        }
    }
}
'''
swift += guardian + "\n"
swift += r'''
enum CompletePasscodeStyleEngine {
    static let maximumPasscodeImageBytes = 8 * 1024 * 1024
    static func rearmReleasedOriginalsIfNeeded(currentTargets: Set<String>) throws {}
    static func basePath() -> String? { Fixture.allowedPasscode.deletingLastPathComponent().path }
    static func targetPaths(in basePath: String) -> [String: [String]] {
        ["0": [Fixture.allowedPasscode.path]]
    }
    static func read(_ path: String, maximumSize: Int) -> Data? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              data.count <= maximumSize else { return nil }
        return data
    }
'''
swift += passcode_restore + "\n}\n"
swift += r'''
enum CompleteCardStyleEngine {
    struct CardTarget { let imagePath: String; let directoryPath: String }
    static let cardRoots = [Fixture.root.appendingPathComponent("Cards").path]
    static let fileNames = ["cardBackground@2x.png", "cardBackgroundCombined@2x.png"]
    static func firstCard() -> CardTarget? {
        CardTarget(imagePath: Fixture.allowedCard.path,
                   directoryPath: Fixture.allowedCard.deletingLastPathComponent().path)
    }
    static func verifiedWrite(_ data: Data, to path: String) throws {
        Fixture.attempted.append(path)
        try data.write(to: URL(fileURLWithPath: path))
    }
    static func clearCache(for card: CardTarget) {}
'''
swift += card_target + "\n" + card_restore + "\n}\n"
swift += r'''
try FileManager.default.createDirectory(
    at: Fixture.root.appendingPathComponent("EagleCompleteStyles", isDirectory: true),
    withIntermediateDirectories: true)
try FileManager.default.createDirectory(
    at: Fixture.allowedPasscode.deletingLastPathComponent(), withIntermediateDirectories: true)
try FileManager.default.createDirectory(
    at: Fixture.allowedCard.deletingLastPathComponent(), withIntermediateDirectories: true)
let before = Data("old".utf8)
let desired = Data("new".utf8)
for url in [Fixture.allowedPasscode, Fixture.roguePasscode,
            Fixture.allowedCard, Fixture.rogueCard] {
    try before.write(to: url)
}
let unauthorizedPasscode = CompleteStyleFileSnapshot(
    path: Fixture.roguePasscode.path, data: desired)
let unauthorizedCard = CompleteStyleFileSnapshot(
    path: Fixture.rogueCard.path, data: desired)
let snapshot = CompleteStyleUndoSnapshot(
    createdAt: Date(), previousActiveName: nil, previousActivePackID: nil,
    previousVisualPackID: nil, passcodeFiles: [unauthorizedPasscode],
    cardFile: unauthorizedCard, installedWallpaperPaths: [],
    changedComponents: ["passcode", "card"])
let encoder = PropertyListEncoder()
encoder.outputFormat = .binary
let payload = try encoder.encode(snapshot)
let forged = EagleGuardianCheckpoint(
    formatVersion: 1, id: UUID(), createdAt: Date(), title: "forged",
    components: ["passcode", "card"], snapshotPayload: payload,
    snapshotDigest: EagleIntegrity.digest(payload),
    manifest: [unauthorizedPasscode, unauthorizedCard].map {
        EagleGuardianManifestEntry(path: $0.path, byteCount: $0.data.count,
                                   digest: EagleIntegrity.digest($0.data))
    })
let accepted = try forged.verifiedSnapshot()
Fixture.require(accepted.passcodeFiles.count == 1 && accepted.cardFile != nil,
                "forged checkpoint did not pass its own digest")
let mixedPasscode = CompleteStyleFileSnapshot(path: Fixture.allowedPasscode.path,
                                              data: desired)
do {
    _ = try CompletePasscodeStyleEngine.restoreSnapshot([mixedPasscode, unauthorizedPasscode])
} catch {}
Fixture.require(Fixture.attempted.isEmpty,
                "mixed Passcode snapshot wrote a valid target before rejecting the rogue target")
let oversized = CompleteStyleFileSnapshot(
    path: Fixture.allowedPasscode.path, data: Data(repeating: 0x41, count: 8 * 1024 * 1024 + 1))
do { _ = try CompletePasscodeStyleEngine.restoreSnapshot([oversized]) } catch {}
Fixture.require(Fixture.attempted.isEmpty,
                "oversized Passcode checkpoint reached the writer before size rejection")
var passcodeRejected = false
do {
    _ = try CompletePasscodeStyleEngine.restoreSnapshot(accepted.passcodeFiles)
} catch { passcodeRejected = true }
var cardRejected = false
do {
    try CompleteCardStyleEngine.restoreSnapshot(accepted.cardFile!)
} catch { cardRejected = true }
guard passcodeRejected && cardRejected && Fixture.attempted.isEmpty,
      try Fixture.journal.load() == .absent,
      try Data(contentsOf: Fixture.roguePasscode) == before,
      try Data(contentsOf: Fixture.rogueCard) == before else {
    print("RED: forged Guardian or Undo target reached a Styles writer")
    exit(2)
}
let olderCard = Fixture.root.appendingPathComponent(
    "Cards/older.pkpass/cardBackgroundCombined@2x.png")
try FileManager.default.createDirectory(
    at: olderCard.deletingLastPathComponent(), withIntermediateDirectories: true)
try before.write(to: olderCard)
let outsideCard = Fixture.root.appendingPathComponent("cardBackground@2x.png")
try before.write(to: outsideCard)
let linkedDirectory = Fixture.root.appendingPathComponent("Cards/link.pkpass")
try FileManager.default.createSymbolicLink(
    at: linkedDirectory, withDestinationURL: Fixture.root)
let linkedCard = linkedDirectory.appendingPathComponent("cardBackground@2x.png")
let traversalCard = Fixture.root.appendingPathComponent(
    "Cards/../cardBackground@2x.png")
for path in [linkedCard.path, traversalCard.path] {
    do { try CompleteCardStyleEngine.restoreSnapshot(
        CompleteStyleFileSnapshot(path: path, data: desired))
    } catch {}
}
Fixture.require(Fixture.attempted.isEmpty,
                "Card snapshot wrote through a linked or traversing recovery path")
let outsideCardAfter = try Data(contentsOf: outsideCard)
Fixture.require(outsideCardAfter == before,
                "Card restore modified a file outside the Wallet Card root")
let validPasscode = CompleteStyleFileSnapshot(path: Fixture.allowedPasscode.path,
                                              data: desired)
let validCard = CompleteStyleFileSnapshot(path: Fixture.allowedCard.path, data: desired)
let passcodeCount = try CompletePasscodeStyleEngine.restoreSnapshot([validPasscode])
Fixture.require(passcodeCount == 1,
                "legitimate Passcode snapshot was blocked")
Fixture.require(try! Fixture.journal.load() == .active,
                "legitimate Passcode write lacked an active mutation receipt")
try CompleteCardStyleEngine.restoreSnapshot(validCard)
try CompleteCardStyleEngine.restoreSnapshot(
    CompleteStyleFileSnapshot(path: olderCard.path, data: desired))
let restoredPasscode = try Data(contentsOf: Fixture.allowedPasscode)
let restoredCard = try Data(contentsOf: Fixture.allowedCard)
Fixture.require(restoredPasscode == desired,
                "legitimate Passcode restore did not read back")
Fixture.require(restoredCard == desired,
                "legitimate Card restore did not read back")
let restoredOlderCard = try Data(contentsOf: olderCard)
Fixture.require(restoredOlderCard == desired,
                "older Card checkpoint in the supported family was blocked")
print("PASS: forged Guardian and Undo targets blocked before writer; legitimate paths restored")
'''

with tempfile.TemporaryDirectory(prefix="eagle-guardian-target-boundary-") as directory:
    work = Path(directory)
    source = work / "main.swift"
    source.write_text(swift)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5",
        str(ROOT / app_source_path("EagleCore/Styles/EagleStyleRecoverySnapshot.swift")),
        str(ROOT / app_source_path("EagleAdapters/Styles/EagleStylePasscodeMutationJournal.swift")),
        str(source), "-o", str(binary),
    ], check=True, timeout=120)
    result = subprocess.run([str(binary), str(work)], check=False, timeout=60)
    sys.exit(result.returncode)
