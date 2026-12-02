#!/usr/bin/env python3
"""Typecheck the Card gallery and exercise its persisted selection rules."""

from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / "EagleSources/EagleServices/Wallet/EagleWalletThemeCatalog.swift"
SELECTION = ROOT / "EagleSources/EagleServices/Wallet/EagleWalletThemeSelection.swift"
GALLERY = ROOT / "EagleSources/views/tweaks/CardThemeGalleryView.swift"


def run(*command: str) -> None:
    subprocess.run(command, check=True, cwd=ROOT)


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-card-gallery-") as directory:
        temp = Path(directory)
        ios_stub = temp / "iOSStubs.swift"
        ios_stub.write_text(
            """import Foundation
import SwiftUI
struct EagleWalletCard { let imgpath: String }
enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
}
extension View {
    func eagleScreenBackdrop() -> some View { self }
}
"""
        )
        sdk = subprocess.check_output(
            ["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True
        ).strip()
        run(
            "xcrun", "swiftc", "-typecheck", "-swift-version", "5",
            "-default-isolation", "MainActor", "-sdk", sdk,
            "-target", "arm64-apple-ios16.0-simulator",
            str(ios_stub), str(CATALOG), str(SELECTION), str(GALLERY),
        )

        host_stub = temp / "HostStubs.swift"
        host_stub.write_text(
            """import Foundation
struct EagleWalletTheme {
    static func contains(_ id: String) -> Bool { ["orbit", "forest"].contains(id) }
}
struct EagleWalletCard { let imgpath: String }
@main struct Verify {
    @MainActor static func main() {
        let suite = "eagle.wallet.gallery.fixture." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { fatalError("suite") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = EagleWalletThemeSelection(defaults: defaults)
        let first = EagleWalletCard(imgpath: "/cards/first.png")
        let second = EagleWalletCard(imgpath: "/cards/second.png")
        let artwork = Data("original artwork".utf8)
        let changed = Data("changed externally".utf8)

        assert(store.favorites().isEmpty)
        store.setFavorite(true, themeID: "orbit")
        store.setFavorite(true, themeID: "unknown")
        assert(store.favorites() == ["orbit"])
        store.setFavorite(true, themeID: "forest")
        assert(EagleWalletThemeSelection(defaults: defaults).favorites() == ["orbit", "forest"])
        store.setFavorite(false, themeID: "orbit")
        assert(store.favorites() == ["forest"])

        store.markApplied("orbit", to: first, artwork: artwork)
        assert(store.activeThemeID(for: first, currentArtwork: artwork) == "orbit")
        assert(store.activeThemeID(for: first, currentArtwork: changed) == nil)
        assert(store.activeThemeID(for: first, currentArtwork: nil) == nil)
        assert(store.activeThemeID(for: second, currentArtwork: artwork) == nil)
        store.markApplied("forest", to: second, artwork: changed)
        store.clearActive(for: first)
        assert(store.activeThemeID(for: first, currentArtwork: artwork) == nil)
        assert(store.activeThemeID(for: second, currentArtwork: changed) == "forest")
        store.markApplied("unknown", to: first, artwork: artwork)
        assert(store.activeThemeID(for: first, currentArtwork: artwork) == nil)
        print("PASS: favorites, per-card active state, byte verification and reset")
    }
}
"""
        )
        binary = temp / "verify"
        run("swiftc", "-swift-version", "5", "-o", str(binary),
            str(SELECTION), str(host_stub))
        run(str(binary))
    print("PASS: iOS 16 Card gallery typecheck")


if __name__ == "__main__":
    main()
