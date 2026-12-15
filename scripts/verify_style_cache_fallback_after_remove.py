#!/usr/bin/env python3
"""Execute the real Passcode/Wallpaper cache fallback bodies with a stub cache."""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
VIEW = ROOT / "EagleSources/views/styles/CompleteStylesView.swift"


def main() -> None:
    source = VIEW.read_text()
    methods = []
    for marker in ("    private func passcodeImages(", "    private func installWallpaper("):
        body = declaration(source, marker)
        assert body.count("cache.remove(") == 1
        assert "forceRefresh: true" in body
        methods.append(body.replace("    private func", "    func", 1))

    harness = '''import Foundation

struct CompleteStyleCachedResource: Sendable {
    let data: Data
    let cameFromCache: Bool
}
struct CompleteStylePack {
    let passcodeURL: URL
    let wallpaperURL: URL
}
enum FixtureError: Error { case corrupt }
enum CompletePasscodeStyleEngine {
    static func images(from data: Data) throws -> [String: Data] {
        if data == Data([1]) { throw FixtureError.corrupt }
        return ["0": data]
    }
}
struct TendiesInstallResult { let data: Data }
struct EagleDarkSwordPosterBoardAccess {}
enum TendiesInstaller {
    static let maximumCompressedSize = 100
    static func install(data: Data, engine: EagleDarkSwordPosterBoardAccess) throws -> TendiesInstallResult {
        _ = engine
        if data == Data([1]) { throw FixtureError.corrupt }
        return TendiesInstallResult(data: data)
    }
}
@MainActor final class FixtureLogger {
    var messages = [String]()
    func log(_ message: String) { messages.append(message) }
}
@MainActor let globallogger = FixtureLogger()
@MainActor final class CompleteStyleResourceCache {
    static let shared = CompleteStyleResourceCache()
    var removalSucceeds = false
    var refreshCount = 0
    func resource(at url: URL, maximumSize: Int,
                  forceRefresh: Bool = false) async throws -> CompleteStyleCachedResource {
        _ = url; _ = maximumSize
        if forceRefresh {
            refreshCount += 1
            return CompleteStyleCachedResource(data: Data([2]), cameFromCache: false)
        }
        return CompleteStyleCachedResource(data: Data([1]), cameFromCache: true)
    }
    func remove(_ url: URL) -> Bool { _ = url; return removalSucceeds }
}
@MainActor final class Harness {
''' + "\n\n".join(methods) + '''
}

@main enum Run {
    @MainActor static func main() async throws {
        let cache = CompleteStyleResourceCache.shared
        let pack = CompleteStylePack(
            passcodeURL: URL(string: "https://example.invalid/passcode")!,
            wallpaperURL: URL(string: "https://example.invalid/wallpaper")!
        )
        for removalSucceeds in [false, true] {
            cache.removalSucceeds = removalSucceeds
            cache.refreshCount = 0
            globallogger.messages.removeAll()
            let passcode = try await Harness().passcodeImages(for: pack)
            precondition(passcode.images["0"] == Data([2]) && !passcode.cameFromCache)
            precondition(cache.refreshCount == 1,
                         "Passcode fallback did not download fresh bytes")
            precondition(globallogger.messages.count == (removalSucceeds ? 0 : 1),
                         "Passcode retirement failure was not reported exactly once")

            cache.refreshCount = 0
            globallogger.messages.removeAll()
            let wallpaper = try await Harness().installWallpaper(pack)
            precondition(wallpaper.result.data == Data([2]) && !wallpaper.cameFromCache)
            precondition(cache.refreshCount == 1,
                         "Wallpaper fallback did not download fresh bytes")
            precondition(globallogger.messages.count == (removalSucceeds ? 0 : 1),
                         "Wallpaper retirement failure was not reported exactly once")
        }
        print("PASS: actual Passcode/Wallpaper fallback refreshes fresh bytes after successful or failed retirement")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-style-remove-fallback-") as temp:
        fixture = Path(temp) / "Fallback.swift"
        binary = Path(temp) / "check"
        fixture.write_text(harness)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(fixture), "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=90)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=20)


if __name__ == "__main__":
    main()
