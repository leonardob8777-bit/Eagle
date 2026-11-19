#!/usr/bin/env python3
"""Check SpringBoard Customizer writes and restart forwarding without device changes."""
from pathlib import Path
from eagle_project_paths import app_source_path
from manager_name_test_support import require_no_manager_dependency
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
for path in (
    app_source_path("views/tweaks/sbcustomizer/SBCustomizerHandler.swift"),
    app_source_path("views/tweaks/sbcustomizer/SpringBoardView.swift"),
):
    require_no_manager_dependency((root / path).read_text())

swift = r'''
import Foundation

final class EagleAccessManager {
    static let shared = EagleAccessManager()
    var calls: [String] = []
    func lara_overwritefile(target: String, data: Data) -> (ok: Bool, message: String) {
        calls.append("write:\(target):\(data.count)")
        return (data == Data("valid".utf8), "recorded")
    }
    func respring() { calls.append("respring") }
}

@main struct Checks {
    static func main() {
        let manager = EagleAccessManager()
        let access = EagleSpringBoardCustomizerAccess.legacy(manager: manager)
        let target = "/System/Library/PrivateFrameworks/CoreMaterial.framework/dockDark.materialrecipe"
        let accepted = access.write(Data("valid".utf8), to: target)
        let rejected = access.write(Data("bad".utf8), to: target)
        precondition(accepted.ok && accepted.message == "recorded")
        precondition(!rejected.ok && rejected.message == "recorded")
        access.requestRespring()
        precondition(manager.calls == ["write:\(target):5", "write:\(target):3", "respring"])
        precondition(EagleAccessManager.shared.calls.isEmpty)
        print("PASS: same target/data, result propagation and user-requested respring")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-sb-customizer-") as directory:
    folder = Path(directory)
    source = folder / "Checks.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/SpringBoard/EagleSpringBoardCustomizerAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
