#!/usr/bin/env python3
"""Check the Card themes, how they are downloaded, and the persisted selection rules.

Card themes are published in Eagle-Gallery (catalogs/card-v1.json) and downloaded by
EagleCardThemeStore; none ship inside the app. The screen itself is typechecked with the app:
it shares its pieces with Wallpapers and Passcode.
"""

import hashlib
from pathlib import Path
import re
import struct
import subprocess
import tempfile
import zlib


ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / "EagleSources/EagleServices/Wallet/EagleWalletThemeCatalog.swift"
SELECTION = ROOT / "EagleSources/EagleServices/Wallet/EagleWalletThemeSelection.swift"
GALLERY = ROOT / "EagleSources/views/tweaks/CardThemeGalleryView.swift"
CARD = ROOT / "EagleSources/views/tweaks/CardView.swift"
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
    built_in = re.search(r'static let builtIn: \[Self\] = \[(.*?)\n    \]', source, re.S)
    assert built_in, "builtIn missing"
    ids = re.findall(r'\.init\(id: "([^"]+)"', built_in[1])
    # Saved favorites and active records keep these IDs: never reorder or rename.
    assert ids == ORIGINAL_IDS, ids
    retired = re.search(r'retiredIDs: Set<String> = \[(.*?)\]', source, re.S)
    assert retired, "retiredIDs missing"
    assert sorted(re.findall(r'"([^"]+)"', retired[1])) == sorted(ORIGINAL_IDS), "retired set must be the original ten"
    assert "static var visible: [Self] { EagleCardThemeStore.shared.themes.map(Self.init(remote:)) }" in source
    assert "static var catalog: [Self] { builtIn + visible }" in source
    apply = source.split("static func applicationData(", 1)[1]
    assert apply.index("EagleCardThemeStore.shared.imageData(for: theme.id)") < apply.index("render(theme")

    store = STORE.read_text()
    # Every download has a limit, and nothing is shown or applied without checking its bytes.
    assert "URLSession" not in store and store.count("EagleBoundedDownloadedData.fetch(") == 2
    assert store.count("EagleRemoteCardThemeCatalog.expectedImage(at:") == 3
    bundled = sorted(p.name for p in ASSETS.glob("CardTheme*.imageset"))
    assert not bundled, f"unexpected Card theme images: {bundled}"

    gallery, card = GALLERY.read_text(), CARD.read_text()
    assert "EagleWalletTheme.visible" in gallery and "EagleWalletTheme.catalog" not in gallery
    # The screen only says what was chosen; CardView writes.
    for writer in ("writePreferLocal", "applicationData", "markApplied", "fileAccess", "backupService"):
        assert writer not in gallery, f"{writer} belongs in CardView"
    # The person's own cards are only named, to choose one: their pictures are never on screen.
    assert not re.search(r"\bEagleWalletCard\b", gallery), "Card shows themes only"
    assert "previewimg(" not in card and "PDFDocument(data:" not in card
    # Applied or not, it looks the same; only VoiceOver says which one is active.
    assert gallery.count("activeThemeIDs") == 2 and ".accessibilityValue(activeThemeIDs.contains(" in gallery
    print(f"PASS: {len(ids)} original Card designs retired; Card shows Eagle-Gallery's themes")


def fixture_png(width: int, height: int) -> bytes:
    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = b"".join(b"\x00" + b"\x20\x30\x40" * width for _ in range(height))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


def check_remote_rules(temp: Path) -> None:
    """Runs the catalog rules from EagleCardThemeStore.swift on the Mac."""
    source = STORE.read_text()
    rules = source[:source.index("/// Card themes published in Eagle-Gallery")]
    rules = rules.replace("import UIKit\n", "").replace("import Combine\n", "")
    (temp / "Rules.swift").write_text(rules)
    good = fixture_png(1200, 757)
    small = fixture_png(600, 378)
    (temp / "good.png").write_bytes(good)
    (temp / "small.png").write_bytes(small)
    digest = hashlib.sha256(good).hexdigest()
    small_digest = hashlib.sha256(small).hexdigest()
    (temp / "RulesMain.swift").write_text(f"""import Foundation
let prefix = "https://raw.githubusercontent.com/leonardob8777-bit/Eagle-Gallery/main/card/themes/"
func theme(_ id: String, image: String? = nil, sha: String = "{digest}", bytes: Int = {len(good)},
           width: Int = 1200) -> String {{
    let url = image ?? prefix + id + ".png"
    return \"\"\"
    {{"id":"\\(id)","names":{{"en":"Name"}},"category":"y2k","categoryNames":{{"en":"Y2K"}},
     "image":"\\(url)","sha256":"\\(sha)","byteCount":\\(bytes),"width":\\(width),"height":757}}
    \"\"\"
}}
func catalog(_ themes: [String], version: Int = 1) -> Data {{
    Data("{{\\"schemaVersion\\":\\(version),\\"themes\\":[\\(themes.joined(separator: ","))]}}".utf8)
}}
func accepts(_ data: Data) -> Bool {{
    (try? EagleRemoteCardThemeCatalog.decode(data, reservedIDs: ["midnight-orbit"])) != nil
}}
@main struct VerifyRules {{
    static func main() throws {{
        let decoded = try EagleRemoteCardThemeCatalog.decode(catalog([theme("chrome-fang"), theme("blur-star")]),
                                                             reservedIDs: ["midnight-orbit"])
        precondition(decoded.map(\\.id) == ["chrome-fang", "blur-star"])
        precondition(!accepts(catalog([theme("chrome-fang")], version: 2)), "schema")
        precondition(!accepts(catalog([theme("a"), theme("a")])), "duplicate id")
        precondition(!accepts(catalog([theme("midnight-orbit")])), "reserved id")
        precondition(!accepts(catalog([theme("Bad ID")])), "id format")
        precondition(!accepts(catalog([theme("x", image: "https://example.com/card/themes/x.png")])), "host")
        precondition(!accepts(catalog([theme("x", image: "http://raw.githubusercontent.com/leonardob8777-bit/Eagle-Gallery/main/card/themes/x.png")])), "https")
        precondition(!accepts(catalog([theme("x", image: prefix + "a/x.png")])), "nested")
        precondition(!accepts(catalog([theme("x", image: prefix + "x.png?v=1")])), "query")
        precondition(!accepts(catalog([theme("x", image: prefix + "x.jpg")])), "png only")
        precondition(!accepts(catalog([theme("x", sha: "ABC")])), "sha format")
        precondition(!accepts(catalog([theme("x", width: 1000)])), "size")
        let good = try Data(contentsOf: URL(fileURLWithPath: "{temp / 'good.png'}"))
        let small = try Data(contentsOf: URL(fileURLWithPath: "{temp / 'small.png'}"))
        let item = decoded[0]
        precondition(EagleRemoteCardThemeCatalog.isExpectedImage(good, for: item), "good image")
        var tampered = good; tampered[tampered.count - 20] ^= 0xff
        precondition(!EagleRemoteCardThemeCatalog.isExpectedImage(tampered, for: item), "tampered bytes")
        let smallTheme = try EagleRemoteCardThemeCatalog.decode(
            catalog([theme("s", sha: "{small_digest}", bytes: {len(small)})]), reservedIDs: [])[0]
        precondition(!EagleRemoteCardThemeCatalog.isExpectedImage(small, for: smallTheme), "pixel size")
        print("PASS: remote card catalog rules (schema, IDs, host/path, SHA-256, 1200x757)")
    }}
}}
""")
    binary = temp / "rules"
    run("swiftc", "-swift-version", "5", "-parse-as-library", "-o", str(binary),
        str(BOUNDED_DOWNLOAD), str(temp / "Rules.swift"), str(temp / "RulesMain.swift"))
    run(str(binary))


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
enum EagleBackdrop { static let storageKey = "backdrop" }
extension EnvironmentValues {
    var eagleBackdropShift: CGFloat { 0 }
}
extension View {
    func eagleBackdropText() -> some View { self }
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
            str(ios_stub), str(CATALOG), str(SELECTION),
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
        check_remote_rules(temp)
    print("PASS: iOS 16 Card themes typecheck")


if __name__ == "__main__":
    main()
