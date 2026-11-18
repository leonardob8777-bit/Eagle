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
        print("PASS: missing cache, empty cache, nested PNG digits and ignored extensions")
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
