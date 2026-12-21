#!/usr/bin/env python3
"""Typecheck the Card gallery, its original themes, and persisted selection rules.

Remote card artwork remains disabled until redistribution rights are documented.
"""

from pathlib import Path
import re
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / "EagleSources/EagleServices/Wallet/EagleWalletThemeCatalog.swift"
SELECTION = ROOT / "EagleSources/EagleServices/Wallet/EagleWalletThemeSelection.swift"
GALLERY = ROOT / "EagleSources/views/tweaks/CardThemeGalleryView.swift"
TIMELINE = ROOT / "EagleSources/views/new/EagleAmbientTimeline.swift"
STORE = ROOT / "EagleSources/EagleServices/Wallet/EagleCardThemeStore.swift"
LIKES = ROOT / "EagleSources/EagleCore/Likes/EagleLikes.swift"
LIKE_MUTATIONS = ROOT / "EagleSources/EagleCore/Likes/EagleLikeMutationCoordinator.swift"
BOUNDED_DOWNLOAD = ROOT / "EagleSources/EagleCore/Networking/EagleBoundedDownloadedData.swift"
SPINNER = ROOT / "EagleSources/views/new/EagleMarkSpinner.swift"
GLASS = ROOT / "EagleSources/views/new/EagleGlass.swift"


def run(*command: str) -> None:
    subprocess.run(command, check=True, cwd=ROOT)


ORIGINAL_IDS = [
    "midnight-orbit", "silver-rays", "polar-light", "golden-hour", "rose-prism",
    "electric-blue", "copper-glow", "forest-ridge", "ocean-current", "dusk-valley",
]
ASSETS = ROOT / "EagleSources/other/media.xcassets"


def check_catalog() -> None:
    source = CATALOG.read_text()
    built_in = re.search(r'static let catalog: \[Self\] = \[(.*?)\n    \]', source, re.S)
    assert built_in, "original catalog missing"
    ids = re.findall(r'\.init\(id: "([^"]+)"', built_in[1])
    # Saved favorites and active records keep these IDs: never reorder or rename.
    assert ids == ORIGINAL_IDS, ids
    assert "static var visible: [Self] { catalog }" in source
    assert "EagleRemoteCardTheme" not in source
    assert "EagleCardThemeStore.shared.themes" not in source

    store = STORE.read_text()
    assert "URLSession" not in store and "URLRequest" not in store
    assert "Data(contentsOf:" not in store and "EagleRemoteCardTheme" not in store
    bundled = sorted(p.name for p in ASSETS.glob("CardTheme*.imageset"))
    assert not bundled, f"unexpected Card theme images: {bundled}"
    print(f"PASS: {len(ids)} original Card themes visible; remote artwork disabled")


def main() -> None:
    check_catalog()
    with tempfile.TemporaryDirectory(prefix="eagle-card-gallery-") as directory:
        temp = Path(directory)
        ios_stub = temp / "iOSStubs.swift"
        ios_stub.write_text(
            """import Foundation
import SwiftUI
struct EagleWalletCard { let imgpath: String }
enum EagleLaunchSplash { static let mark = Path() }
enum EagleLanguage: String { case en }
enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
    static var language: EagleLanguage { .en }
}
struct EaglePressableStyle: ButtonStyle {
    enum Kind { case card, row, swatch }
    let kind: Kind
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
extension View {
    func eagleSymbolPop<Trigger: Equatable>(_ trigger: Trigger) -> some View { self }
}
extension View {
    func eagleScreenBackdrop() -> some View { self }
    func eagleBackdropText() -> some View { self }
}
final class EagleWalletCardAccess: ObservableObject {
    static let live = EagleWalletCardAccess()
    var canMutate = false
    var providerIdentifier = "darksword"
    func refreshProbeIfNeeded() {}
}
final class EagleHotd0gAccessState: ObservableObject {
    static let shared = EagleHotd0gAccessState()
    @Published var generation = UUID()
}
struct EagleApplyButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
struct EagleAccessView: View {
    init(compact: Bool = false, onReady: (() -> Void)? = nil) {}
    var body: some View { EmptyView() }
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
            str(ios_stub), str(CATALOG), str(SELECTION), str(GALLERY), str(TIMELINE),
            str(STORE), str(LIKES), str(LIKE_MUTATIONS), str(BOUNDED_DOWNLOAD),
            str(SPINNER), str(GLASS),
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
        // An older favorite not currently in the catalog is preserved.
        defaults.set(["forest", "later"], forKey: "eagle.wallet.themes.favorites.v1")
        store.setFavorite(true, themeID: "orbit")
        assert(Set(defaults.stringArray(forKey: "eagle.wallet.themes.favorites.v1") ?? []) == ["forest", "later", "orbit"])
        store.setFavorite(false, themeID: "orbit")

        store.markApplied("orbit", to: first, artwork: artwork)
        assert(store.activeThemeID(for: first, currentArtwork: artwork) == "orbit")
        assert(store.activeThemeID(for: first, currentArtwork: changed) == nil)
        assert(store.activeThemeID(for: first, currentArtwork: nil) == nil)
        assert(store.activeThemeID(for: second, currentArtwork: artwork) == nil)
        store.markApplied("forest", to: second, artwork: changed)
        assert(store.activeThemeID(forOnlyCardIn: []) { _ in artwork } == nil)
        assert(store.activeThemeID(forOnlyCardIn: [first, second]) { _ in artwork } == nil)
        assert(store.activeThemeID(forOnlyCardIn: [second]) { _ in changed } == "forest")
        assert(store.activeThemeID(forOnlyCardIn: [second]) { _ in artwork } == nil)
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
