#!/usr/bin/env python3
"""Check the animated installer with a controlled builder and recording writer."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

repo = Path(__file__).resolve().parents[1]
view_path = app_source_path("views/wallpapers/AnimatedWallpapersView.swift")
previous = subprocess.check_output(["git", "show", "3530fcc:lara/views/wallpapers/AnimatedWallpapersView.swift"], cwd=repo, text=True)
start = previous.index("nonisolated private final class AnimatedWallpaperCancellation:")
end = previous.index("nonisolated enum PosterBoardWriter", start)
installer = repo / app_source_path("EagleServices/Wallpapers/EagleAnimatedWallpaperInstaller.swift")
expected = previous[start:end].replace(
    "final class AnimatedWallpaperInstaller:", "@MainActor\nfinal class EagleAnimatedWallpaperInstaller:", 1
).replace("LaraL10n", "EagleLocalization")
expected = expected.replace(
    "func install(video: URL, autoReverses: Bool)",
    "func install(movie: EagleWallpaperMovie, autoReverses: Bool)", 1
).replace(
    "Task.detached(priority: .userInitiated) { [self, cancellation] in",
    "Task.detached(priority: .userInitiated) { [self, cancellation, movie] in", 1
).replace(
    "video: video,", "video: movie.url,", 1
)
expected = expected.replace(
    "var buildRoot: URL?", "var completedBuild: AnimatedWallpaperBuilder.BuildResult?", 1
).replace(
    "buildRoot = build.workingRoot", "completedBuild = build", 1
).replace(
    "if let buildRoot {\n                try? FileManager.default.removeItem(at: buildRoot)\n            }",
    "_ = completedBuild?.cleanup()", 1
)
expected = expected.replace(
    "                    self.isWorking = false\n                    self.didInstall = true",
    "                    self.didInstall = true", 1
).replace(
    "                    self.isWorking = false\n                    self.didInstall = false",
    "                    self.didInstall = false", 1
).replace(
    "            _ = completedBuild?.cleanup()\n",
    "            _ = completedBuild?.cleanup()\n"
    "            // Keep the install gate held through the picker launch and temporary\n"
    "            // cleanup. A second tap must not start while the first operation\n"
    "            // can still update its result or remove its build files.\n"
    "            await MainActor.run { self.isWorking = false }\n", 1
)
# Whoever shows the result knows when only Wallpapers did not open, which is not an error of the wallpaper.
for old, new in (
    ("    @Published private(set) var didInstall = false\n",
     "    @Published private(set) var didInstall = false\n"
     "    /// The wallpaper was added, but Wallpapers did not open: nothing failed with the wallpaper itself.\n"
     "    private(set) var pickerFailed = false\n"),
    ("        didInstall = false\n        resultMessage = nil\n",
     "        didInstall = false\n        pickerFailed = false\n        resultMessage = nil\n"),
    ("PosterBoard launch success=\\(opened)\")\n", "PosterBoard launch success=\\(opened)\")\n        pickerFailed = !opened\n"),
):
    assert expected.count(old) == 1, old
    expected = expected.replace(old, new, 1)
# The prepared Lara branch captures a Sendable provider before leaving the UI
# actor. The preserved default branch still executes the original writer.
expected = expected.replace(
    "        let prepared = access.isPrepared()\n        guard !isWorking, prepared || EaglePosterBoardUUID.allowsInstallWithoutPreparing else { return }",
    "        let prepared = access.isPrepared()\n"
    "        let selectedEngine = EaglePosterBoardAccesses.selected\n"
    "        let laraEngine: (any EaglePosterBoardAccess)? = selectedEngine.identifier == \"lara\" ? selectedEngine : nil\n"
    "        guard !isWorking, prepared || EaglePosterBoardUUID.allowsInstallWithoutPreparing else { return }\n"
    "        if let laraEngine, !laraEngine.canAttemptAccess { return }", 1
)
expected = expected.replace(
    "                _ = try PosterBoardWriter.install(descriptor: build.descriptorURL)",
    "                if let laraEngine {\n"
    "                    let proof = try laraEngine.verifyAccess()\n"
    "                    guard proof.canRead, proof.canWrite, proof.writeProbeVerified else {\n"
    "                        throw AnimatedWallpaperError.posterBoardUnavailable\n"
    "                    }\n"
    "                    _ = try laraEngine.installDescriptor(build.descriptorURL,\n"
    "                                                        provider: PosterBoardWriter.collectionsExtension)\n"
    "                } else {\n"
    "                    _ = try PosterBoardWriter.install(descriptor: build.descriptorURL)\n"
    "                }", 1
)
expected = expected.replace("                    if prepared {\n", "                    if prepared && laraEngine == nil {\n", 1)
expected = expected.replace(
    "                    self.resultMessage = prepared\n                        ? EagleLocalization.text(",
    "                    self.resultMessage = laraEngine != nil\n"
    "                        ? EagleLocalization.text(\n"
    "                            en: \"Imported and read back through prepared lara access. Check it in Wallpapers. Gallery Restore retains Eagle's recorded files in its recovery folder.\",\n"
    "                            es: \"Se importó y leyó mediante el acceso preparado de lara. Compruébalo en Fondos. Restaurar en Galería conserva los archivos registrados por Eagle en su carpeta de recuperación.\"\n"
    "                        )\n"
    "                        : prepared ? EagleLocalization.text(", 1
)
assert installer.read_text() == "import Combine\nimport Foundation\n\n" + expected.rstrip() + "\n"
view = (repo / view_path).read_text()
assert view.count("@StateObject private var installer = EagleAnimatedWallpaperInstaller(access: .live)") == 1
assert "class AnimatedWallpaperCancellation" not in view
assert "class AnimatedWallpaperInstaller" not in view
with tempfile.TemporaryDirectory(prefix="eagle-animated-installer-") as directory:
    binary = Path(directory) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
        str(repo / app_source_path("EagleCore/Localization/EagleLocalization.swift")),
        str(installer), str(repo / "scripts/verify_animated_wallpaper_installer.swift"),
        "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
