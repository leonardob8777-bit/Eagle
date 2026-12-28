#!/usr/bin/env python3
"""Check gallery access forwarding and picker error state with native calls stubbed."""
from pathlib import Path
from eagle_project_paths import app_source_path
from manager_name_test_support import require_no_manager_dependency
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
store = repo / app_source_path("EagleServices/Wallpapers/EagleWallpaperGalleryStore.swift")
source = store.read_text()
require_no_manager_dependency(source)
for forbidden in ("globallogger", "launch_app", "PosterBoardWriter"):
    assert forbidden not in source, forbidden
view = (repo / app_source_path("views/wallpapers/WallpaperGalleryView.swift")).read_text()
require_no_manager_dependency(view)
assert view.count("@ObservedObject private var access = EagleWallpaperGalleryAccess.live") == 2
assert "access.canAttemptInstallation()" in view

fixture = r"""
import Combine
import Foundation

@MainActor final class EagleAccessManager: ObservableObject {
    static let shared = EagleAccessManager()
    @Published var sbxready = false
}
@MainActor final class RecordingLog {
    var messages: [String] = []
    func log(_ message: String) { messages.append(message) }
}
@MainActor let globallogger = RecordingLog()
@MainActor enum PosterBoardWriter {
    static var refreshResult = false
    static var refreshCalls = 0
    static func refreshCollections() -> Bool {
        refreshCalls += 1
        return refreshResult
    }
}
@MainActor var launchResult: Int32 = 1
@MainActor var launched: [String] = []
@MainActor func launch_app(_ name: UnsafePointer<CChar>) -> Int32 {
    launched.append(String(cString: name))
    return launchResult
}
nonisolated struct Engine: Sendable {
    let identifier: String
    let canAttemptAccess: Bool
}
@MainActor enum EaglePosterBoardAccesses {
    static var installReady = false
    static var engineID = "darksword"
    static var usesLaraRoute: Bool { engineID == "lara" }
    static var selected: Engine { Engine(identifier: engineID, canAttemptAccess: installReady) }
}
nonisolated struct InstallResult: Sendable {
    let installedCount: Int
    let existingCount: Int
}
nonisolated enum TendiesInstaller {
    static func install(data: Data, engine: Engine) throws -> InstallResult {
        InstallResult(installedCount: 1, existingCount: 0)
    }
}
nonisolated func devicemachine() -> String { "fixture" }
nonisolated func eagleSystemBuild() -> String? { "fixture" }
@MainActor enum EagleWallpaperGalleryTransport {
    static var live: Self { .fixture }
    static var downloads: [String] = []
    case fixture
    func saved() -> [EagleWallpaper] { [] }
    func fetch(forceRefresh: Bool) async throws -> [EagleWallpaper] { [] }
    func download(_ wallpaper: EagleWallpaper) async throws -> Data {
        Self.downloads.append(wallpaper.id)
        return Data([1, 2, 3])
    }
}
@MainActor final class EagleNewItems {
    static let shared = EagleNewItems()
    enum Kind { case wallpaper }
    func observe(_ kind: Kind, ids: [String]) {}
}

@main struct Checks {
    @MainActor static func main() async throws {
        let manager = EagleAccessManager()
        let access = EagleWallpaperGalleryAccess.legacy(manager: manager)
        precondition(access.objectWillChange === manager.objectWillChange)
        var observations = 0
        let observation = access.objectWillChange.sink { observations += 1 }
        precondition(!access.isPrepared())
        manager.sbxready = true
        precondition(access.isPrepared())
        precondition(observations == 1)
        precondition(!access.canAttemptInstallation())
        EaglePosterBoardAccesses.installReady = true
        precondition(access.canAttemptInstallation())
        EaglePosterBoardAccesses.installReady = false
        precondition(!access.canAttemptInstallation())
        observation.cancel()
        precondition(!access.refreshCollections())
        PosterBoardWriter.refreshResult = true
        precondition(access.refreshCollections())
        precondition(PosterBoardWriter.refreshCalls == 2)
        let store = EagleWallpaperGalleryStore(access: access)
        precondition(!store.openWallpaperPicker())
        precondition(store.resultMessage != nil && !store.didInstall)
        precondition(launched == ["com.apple.PosterBoard"])
        store.clearResult()
        precondition(store.resultMessage == nil && !store.didInstall)
        launchResult = 0
        precondition(store.openWallpaperPicker())
        precondition(store.resultMessage == nil)
        precondition(launched == ["com.apple.PosterBoard", "com.apple.PosterBoard"])
        precondition(globallogger.messages == [
            "(wallpaper) PosterBoard launch success=false",
            "(wallpaper) PosterBoard launch success=true",
        ])
        precondition(!EagleAccessManager.shared.sbxready)
        func wallpaper(_ id: String) throws -> EagleWallpaper {
            let data = try JSONSerialization.data(withJSONObject: [
                "id": id, "name": id, "url": "test.tendies", "preview": "preview.png",
                "sha256": String(repeating: "a", count: 64), "byteCount": 3,
                "minimumIOSMajor": 1,
            ])
            return try JSONDecoder().decode(EagleWallpaper.self, from: data)
        }
        EaglePosterBoardAccesses.installReady = true
        // Host macOS can share iOS's major version; this fixture exercises
        // the legacy gallery adapter, not the experimental method prompt.
        let methodKey = "eagle.posterBoard.installationMethod"
        let previousMethod = UserDefaults.standard.object(forKey: methodKey)
        UserDefaults.standard.set("fixture", forKey: methodKey)
        defer {
            if let previousMethod { UserDefaults.standard.set(previousMethod, forKey: methodKey) }
            else { UserDefaults.standard.removeObject(forKey: methodKey) }
        }
        let first = try wallpaper("first")
        let second = try wallpaper("second")
        let installation = Task { await store.install(first) }
        for _ in 0..<200 where !store.didInstall { await Task.yield() }
        precondition(store.didInstall && store.installingID == first.id)
        try? await Task.sleep(nanoseconds: 50_000_000)
        precondition(store.installingID == first.id, "Install gate released during picker-settle delay")
        await store.install(second)
        precondition(EagleWallpaperGalleryTransport.downloads == ["first"], "Second install started during settle")
        await installation.value
        precondition(store.installingID == nil && launched.last == "com.apple.PosterBoard")
        EaglePosterBoardAccesses.engineID = "lara"
        UserDefaults.standard.set("unknown", forKey: methodKey)
        precondition(!EagleWallpaperGalleryAccess.showsExperimentalInstallation,
                     "prepared Lara route cannot display an App Group requirement")
        await store.install(second)
        precondition(EagleWallpaperGalleryTransport.downloads == ["first", "second"] && store.didInstall,
                     "Lara installation cannot require an experimental App Group method prompt")
        precondition(store.resultMessage?.contains("lara") == true)
        print("PASS: gallery readiness, picker, install gate and prepared Lara method routing")
    }
}
"""

with tempfile.TemporaryDirectory(prefix="eagle-wallpaper-access-") as directory:
    folder = Path(directory)
    swift = folder / "Checks.swift"
    swift.write_text(fixture)
    binary = folder / "verify"
    paths = [
        app_source_path("EagleCore/Localization/EagleLocalization.swift"),
        app_source_path("EagleCore/PosterBoard/EaglePosterBoardAccess.swift"),
        app_source_path("EagleCore/Wallpapers/EagleWallpaper.swift"),
        app_source_path("EagleCore/Wallpapers/EagleWallpaperError.swift"),
        app_source_path("EagleServices/Wallpapers/EagleWallpaperGalleryAccess.swift"),
    ]
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        *[str(repo / path) for path in paths], str(store), str(swift), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
