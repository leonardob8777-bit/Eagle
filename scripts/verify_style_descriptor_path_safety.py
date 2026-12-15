#!/usr/bin/env python3
"""Exercise production descriptor snapshot, restore, and removal on safe fixtures."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/styles/CompleteStylesView.swift")).read_text()
engine = view.split("enum CompleteWallpaperStyleEngine {", 1)[1].split("\nstruct CompleteStylesView: View {", 1)[0]
production_base = 'let base = "/private/var/mobile/Containers/Data/Application/"'
assert engine.count(production_base) == 1
assert engine.count("private static func readDescriptorFile(") == 1
assert "let verification = try? readDescriptorFile(" in engine and "mapped: false" in engine
before_open = "let descriptor = String(leaf).withCString {"
assert engine.count(before_open) == 1
engine = engine.replace(production_base, 'let base = "/private/var/tmp/eagle-descriptor-safety-fixtures/"')
# Expose only the extracted production helper to the scratch fixture.
engine = engine.replace("private static func readDescriptorFile(", "static func readDescriptorFile(")
# Inject a test-only replacement exactly between fstatat and openat. The
# production inode comparison remains unchanged.
engine = engine.replace(before_open, "DescriptorReadHook.run(canonical)\n        " + before_open)

posterboard_stub = """enum EaglePosterBoardUUID {
    static func discoverAndSave() -> String? {
        let base = URL(fileURLWithPath: "/private/var/tmp/eagle-descriptor-safety-fixtures", isDirectory: true)
        guard let containers = try? FileManager.default.contentsOfDirectory(
            at: base, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        ) else { return nil }
        for container in containers where UUID(uuidString: container.lastPathComponent) != nil {
            let metadata = container.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
            guard let values = NSDictionary(contentsOf: metadata),
                  values["MCMMetadataIdentifier"] as? String == "com.apple.PosterBoard" else { continue }
            return container.lastPathComponent
        }
        return nil
    }
}
"""

with tempfile.TemporaryDirectory(prefix="eagle-style-descriptor-path-safety-") as folder:
    source = Path(folder) / "Production.swift"
    source.write_text(
        "import Darwin\nimport Foundation\n"
        "struct CompleteStyleFileSnapshot { let path: String; let data: Data }\n"
        "enum EagleGuardianError: Error { case unsafeSnapshot, integrity }\n"
        "enum DescriptorReadHook {\n"
        "    static var callback: ((String) -> Void)?\n"
        "    static func run(_ path: String) { let action = callback; callback = nil; action?(path) }\n"
        "}\n"
        "final class EagleAccessManager {\n"
        "    static let shared = EagleAccessManager()\n"
        "    func logmsg(_ message: String) {}\n"
        "}\n"
        + posterboard_stub +
        "enum CompleteWallpaperStyleEngine {\n" + engine
    )
    binary = Path(folder) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
        str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(source), str(root / "scripts/verify_style_descriptor_path_safety.swift"), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=30)
