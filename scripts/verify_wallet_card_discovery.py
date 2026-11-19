#!/usr/bin/env python3
"""Check Eagle's read-only Wallet discovery against disposable card folders."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from project_banner_test_support import project_previous_project_banner

root = Path(__file__).resolve().parents[1]
view_path = app_source_path("views/tweaks/CardView.swift")
before = subprocess.check_output(
    ["git", "show", "1158fe5:lara/views/tweaks/CardView.swift"], cwd=root, text=True,
)
assert before.count("LaraL10n.text(") == 42
before = before.replace("LaraL10n.text(", "EagleLocalization.text(")
old_model = '''    private static let cardfiles = [
        "cardBackground@2x.png",
        "cardBackgroundCombined@2x.png",
        "cardBackgroundCombined-watch@2x.png"
    ]

    private struct carditem: Identifiable {
        let id: String
        let imgpath: String
        let dirpath: String
        let bundlename: String
        let bgfilename: String
    }
'''
assert before.count(old_model) == 1
before = before.replace(old_model, "    private typealias carditem = EagleWalletCard\n", 1)
assert before.count("let items = scancards()") == 1
before = before.replace("let items = scancards()", "let items = EagleWalletCardDiscovery().scan()", 1)
start = "    private func scancards() -> [carditem] {"
end = "    private func previewimg(for card: carditem) -> UIImage? {"
assert before.count(start) == before.count(end) == 1
before = before[:before.index(start)] + before[before.index(end):]
old_property = "    @ObservedObject private var mgr = laramgr.shared\n"
assert before.count(old_property) == 1
before = before.replace(old_property, old_property + "    private var fileAccess: EagleWalletCardFileAccess { .legacy(manager: mgr) }\n", 1)
old_preview = "if mgr.vfsready, let data = mgr.vfsread(path: card.imgpath, maxSize: 8 * 1024 * 1024) {"
assert before.count(old_preview) == 1
before = before.replace(old_preview, "if let data = fileAccess.readVFS(path: card.imgpath, maximumSize: 8 * 1024 * 1024) {", 1)
access_start = "    private func readprefersbx(path: String, maxsize: Int) -> Data? {"
access_end = "\n}\n\nstruct CardImageDocumentPicker"
assert before.count(access_start) == before.count(access_end) == 1
before = before[:before.index(access_start)] + before[before.index(access_end, before.index(access_start)):]
before = before.replace("readprefersbx(path: ", "fileAccess.readPreferLocal(path: ")
before = before.replace(", maxsize: ", ", maximumSize: ")
before = before.replace("writeprefersbx(path: ", "fileAccess.writePreferLocal(path: ")
old_observation = "    @ObservedObject private var mgr = laramgr.shared\n    private var fileAccess: EagleWalletCardFileAccess { .legacy(manager: mgr) }"
new_observation = "    @ObservedObject private var access = EagleWalletCardAccess.live\n    private var fileAccess: EagleWalletCardFileAccess { access.files }"
assert before.count(old_observation) == 1 and before.count("mgr.sbxready") == 4 and before.count("mgr.respring()") == 1
before = before.replace(old_observation, new_observation)
before = before.replace("mgr.sbxready", "access.sandboxReady")
before = before.replace("mgr.respring()", "access.respring()")
current = (root / view_path).read_text()
# Safety delta: backup/restore/document reads now require complete file data.
current = current.replace("backupService.readVerifiedBackup(", "fileAccess.readPreferLocal(")
current = current.replace("fileAccess.readCompletePreferLocal(", "fileAccess.readPreferLocal(")
for start, end in [
    ("    private func readcardnum(for card: carditem) -> String? {", "    private func backuppassjsonifneeded("),
    ("    private func applycardnum(card: carditem, newsuffix: String) {", "    private func restorepassjson("),
]:
    old_body = before.split(start, 1)[1].split(end, 1)[0]
    new_body = current.split(start, 1)[1].split(end, 1)[0]
    before = before.replace(start + old_body, start + "<pass document seam>\n", 1)
    current = current.replace(start + new_body, start + "<pass document seam>\n", 1)
backup_property = "    private var backupService: EagleWalletCardBackupService { .init(files: fileAccess) }\n"
assert current.count(backup_property) == 1
current = current.replace(backup_property, "", 1)
for start, end in [
    ("    private func applyreplace(", "    private func backupifneeded("),
    ("    private func backupifneeded(", "    private func restoreimg("),
    ("    private func backuppassjsonifneeded(", "    private func applycardnum("),
]:
    old_body = before.split(start, 1)[1].split(end, 1)[0]
    new_body = current.split(start, 1)[1].split(end, 1)[0]
    before = before.replace(start + old_body, start + "<backup seam>\n", 1)
    current = current.replace(start + new_body, start + "<backup seam>\n", 1)
assert before.count("LaraAccessView(compact: true)") == 1
before = before.replace("LaraAccessView(compact: true)", "EagleAccessView(compact: true)", 1)
assert project_previous_project_banner(current) == before, "Card UI, access, editing or restore changed outside documented seams"
print("PASS: Card view parity outside read-only discovery extraction", flush=True)

swift = r'''
import Foundation
func require(_ condition: Bool, _ message: String) { precondition(condition, message) }
@main struct Tests {
    static func main() throws {
        let base = URL(fileURLWithPath: CommandLine.arguments[1])
        let fm = FileManager.default
        let empty = base.appendingPathComponent("empty", isDirectory: true)
        try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        require(EagleWalletCardDiscovery(roots: [empty.path], passDirectories: []).scan().isEmpty,
                "Empty root must return no cards")

        let direct = base.appendingPathComponent("direct", isDirectory: true)
        let card = direct.appendingPathComponent("BundleA", isDirectory: true)
        try fm.createDirectory(at: card, withIntermediateDirectories: true)
        let bytes = Data([1, 2, 3])
        try bytes.write(to: card.appendingPathComponent("cardBackground@2x.png"))
        try Data([4]).write(to: card.appendingPathComponent("cardBackgroundCombined@2x.png"))
        let directResult = EagleWalletCardDiscovery(roots: [empty.path, direct.path], passDirectories: []).scan()
        require(directResult.count == 1, "Direct card count")
        require(directResult[0].id == card.path && directResult[0].dirpath == card.path
                && directResult[0].bundlename == "BundleA" && directResult[0].bgfilename == "cardBackground@2x.png",
                "Direct identity and preferred background")
        require(directResult[0].imgpath == card.appendingPathComponent("cardBackground@2x.png").path,
                "Direct image path")

        let nestedRoot = base.appendingPathComponent("nested", isDirectory: true)
        let inner = nestedRoot.appendingPathComponent("Group/Inner", isDirectory: true)
        try fm.createDirectory(at: inner, withIntermediateDirectories: true)
        try Data([5]).write(to: inner.appendingPathComponent("cardBackgroundCombined-watch@2x.png"))
        let nestedResult = EagleWalletCardDiscovery(roots: [nestedRoot.path], passDirectories: []).scan()
        require(nestedResult.count == 1 && nestedResult[0].bundlename == "Group/Inner"
                && nestedResult[0].dirpath == inner.path, "Nested bundle discovery")

        let passes = base.appendingPathComponent("passes", isDirectory: true)
        let fallback = passes.appendingPathComponent("Wallet/WalletCard", isDirectory: true)
        try fm.createDirectory(at: fallback, withIntermediateDirectories: true)
        try Data([6]).write(to: fallback.appendingPathComponent("cardBackgroundCombined@2x.png"))
        let fallbackResult = EagleWalletCardDiscovery(roots: [empty.path], passDirectories: [passes.path]).scan()
        require(fallbackResult.count == 1 && fallbackResult[0].bundlename == "WalletCard",
                "Pass-directory fallback discovery")
        require(EagleWalletCardDiscovery.pathVariants(for: "/var/mobile/example") ==
                ["/var/mobile/example", "/private/var/mobile/example"], "Var alias order")
        require(EagleWalletCardDiscovery.pathVariants(for: "/private/var/mobile/example") ==
                ["/private/var/mobile/example", "/var/mobile/example"], "Private-var alias order")
        require(EagleWalletCardDiscovery.pathVariants(for: "/tmp/example") == ["/tmp/example"],
                "Unrelated path unchanged")
        let afterScan = try Data(contentsOf: card.appendingPathComponent("cardBackground@2x.png"))
        require(afterScan == bytes, "Discovery must not write card files")
        print("PASS: empty, direct, nested, pass fallback, background priority, path aliases and read-only files")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-wallet-discovery-") as directory:
    folder = Path(directory)
    source = folder / "Tests.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-strict-concurrency=complete",
        "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/Wallet/EagleWalletCardDiscovery.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
