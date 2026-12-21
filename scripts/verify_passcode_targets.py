#!/usr/bin/env python3
"""Check passcode target discovery and source preservation before application."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
screen_path = "lara/views/tweaks/passcode/PasscodeView.swift"
old = subprocess.check_output(["git", "show", f"c790e48:{screen_path}"], cwd=root, text=True)
start = old.index("            let fm = FileManager.default\n            guard let enumerator = fm.enumerator(atPath: basePath)")
end = old.index("            let total = max(Double(selectedKeys.count)", start)
old_block = old[start:end]
assert 'targets[digit, default: []].append("\\(basePath)/\\(file)")' in old_block
guard_end = old_block.index("            var targets:")
new_guard = old_block[old_block.index("            guard let enumerator"):guard_end]
new_guard = new_guard.replace(
    "guard let enumerator = fm.enumerator(atPath: basePath) else {",
    "guard let targets = EaglePasscodeTargets.discover(at: basePath) else {",
)
assert old[:start] + new_guard + old[end:] == subprocess.check_output(
    ["git", "show", f"5548d0d:{screen_path}"], cwd=root, text=True
)

runner = r'''
import Foundation

@main struct Checks {
    nonisolated static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let missing = root.appendingPathComponent("absent").path
        precondition(EaglePasscodeTargets.discover(at: missing) == nil)
        let cache = root.appendingPathComponent("TelephonyUI-15")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        precondition(EaglePasscodeTargets.discover(at: cache.path) == [:])
        for name in ["0.png", "nested/other-2-1--dark.PNG", "nested/2.png", "nested/10.png", "nested/3.jpg"] {
            let file = cache.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(name.utf8).write(to: file)
        }
        let targets = EaglePasscodeTargets.discover(at: cache.path)!
        precondition(Set(targets.keys) == Set(["0", "1", "2"]))
        precondition(targets["0"] == [cache.appendingPathComponent("0.png").path])
        precondition(targets["1"] == [cache.appendingPathComponent("nested/other-2-1--dark.PNG").path])
        precondition(targets["2"] == [cache.appendingPathComponent("nested/2.png").path])
        precondition(EaglePasscodeDigitFilename.digit(in: "other-2-3--light.png") == "3")

        let newer = root.appendingPathComponent("TelephonyUI-16")
        try FileManager.default.createDirectory(at: newer, withIntermediateDirectories: true)
        let png = Data([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 0])
        for variant in ["dark", "light"] {
            for digit in 0...9 {
                try png.write(to: newer.appendingPathComponent("other-2-\(digit)--\(variant).png"))
            }
        }
        precondition(EaglePasscodeTargets.isCompleteCandidate(at: newer.path),
                     "two complete variants should be admitted")
        let bounded = EaglePasscodeTargets.discoverBounded(at: newer.path)
        precondition(bounded?.count == 10 && bounded?.values.allSatisfy({ $0.count == 2 }) == true,
                     "bounded Apply and Restore must see every verified variant")
        let emptyDigit = newer.appendingPathComponent("other-2-0--dark.png")
        try Data().write(to: emptyDigit)
        precondition(!EaglePasscodeTargets.isCompleteCandidate(at: newer.path) &&
                     EaglePasscodeTargets.discoverBounded(at: newer.path) == nil,
                     "Apply must keep rejecting an empty digit")
        let recovered = EaglePasscodeTargets.discoverBounded(
            at: newer.path, recoverableEmpty: { $0 == emptyDigit.path }
        )
        precondition(recovered?["0"]?.contains(emptyDigit.path) == true && recovered?.count == 10,
                     "only an explicitly verified empty target may enter Restore discovery")
        precondition(EaglePasscodeTargets.discoverBounded(
            at: newer.path, recoverableEmpty: { _ in false }
        ) == nil, "unverified empty target must stay closed")
        try png.write(to: emptyDigit)
        let missingDigit = newer.appendingPathComponent("other-2-9--light.png")
        try FileManager.default.removeItem(at: missingDigit)
        precondition(!EaglePasscodeTargets.isCompleteCandidate(at: newer.path),
                     "partial variant must fail before writes")
        precondition(EaglePasscodeTargets.discoverBounded(at: newer.path) == nil,
                     "bounded discovery must reject incomplete digits")
        try png.write(to: missingDigit)
        let badImage = newer.appendingPathComponent("other-2-7--dark.png")
        try Data(repeating: 0, count: 12).write(to: badImage)
        precondition(!EaglePasscodeTargets.isCompleteCandidate(at: newer.path),
                     "invalid PNG header must fail")
        try png.write(to: badImage)
        let linkedDirectory = root.appendingPathComponent("TelephonyUI-18")
        try FileManager.default.createSymbolicLink(at: linkedDirectory, withDestinationURL: newer)
        precondition(!EaglePasscodeTargets.isCompleteCandidate(at: linkedDirectory.path),
                     "linked candidate root must fail")
        let link = newer.appendingPathComponent("linked.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: badImage)
        precondition(!EaglePasscodeTargets.isCompleteCandidate(at: newer.path),
                     "a linked entry must not be followed")
        precondition(EaglePasscodeTargets.discoverBounded(at: newer.path) == nil,
                     "bounded discovery must reject linked entries")
        try FileManager.default.removeItem(at: link)
        for number in 0..<493 {
            try Data([0]).write(to: newer.appendingPathComponent("extra-\(number).txt"))
        }
        precondition(EaglePasscodeTargets.discoverBounded(at: newer.path) == nil,
                     "a cache over the 512-entry budget must stop before Apply or Restore")
        print("PASS: legacy target discovery and complete bounded newer-cache variants")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-passcode-targets-") as directory:
    work = Path(directory)
    source = work / "Checks.swift"
    source.write_text(runner)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeDigitFilename.swift")),
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeTargets.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(work)], check=True, timeout=20)
print("PASS: application screen changed only at target discovery call")
