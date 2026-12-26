#!/usr/bin/env python3
"""Exercise passcode catalog/preview/package transport without network access."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from project_banner_test_support import project_previous_project_banner

root = Path(__file__).resolve().parents[1]
path = "lara/classes/tweaks/passcode/PasscodeGalleryManager.swift"
old = subprocess.check_output(["git", "show", f"446b9b7:{path}"], cwd=root, text=True)
expected = old.replace("    private let repoURLs = [defaultPasscodeRepoURL]", '''    private let repoURLs = [defaultPasscodeRepoURL]
    private let transport: EaglePasscodeGalleryTransport

    init(transport: EaglePasscodeGalleryTransport = .live) {
        self.transport = transport
    }''').replace("URLSession.shared.data(for: request)", "transport.requestData(request)").replace(
    "URLSession.shared.data(for: req)", "transport.requestData(req)"
).replace("URLSession.shared.data(from: fileURL)", "transport.urlData(fileURL)")
store_path = app_source_path("EagleServices/Passcode/EaglePasscodeGalleryStore.swift")
relocated = expected.replace("PasscodeGalleryManager", "EaglePasscodeGalleryStore")
start = relocated.index("let defaultPasscodeRepoURL")
end = relocated.index("@MainActor\nfinal class EaglePasscodeGalleryStore")
models = relocated[start:end].replace("LaraL10n", "EagleLocalization")
for name in ("PasscodeGalleryTheme", "PasscodeRepoData", "PasscodeRepoState"):
    models = models.replace(f"struct {name}:", f"nonisolated struct {name}:")
assert (root / app_source_path("EagleCore/Passcode/EaglePasscodeGalleryModels.swift")).read_text() == (
    "// Passcode gallery catalog models. Original author: neonmodder123, 20/05/2026.\n"
    "import Foundation\n\n" + models.rstrip() + "\n"
)
prior_store = relocated[:start] + relocated[end:]
parse_start = prior_store.index("        let baseURL = url.deletingLastPathComponent()")
parse_end = prior_store.index("    }\n}", parse_start)
parse_body = prior_store[parse_start:parse_end].replace("        let baseURL = url.deletingLastPathComponent()\n\n", "")
assert (root / app_source_path("EagleCore/Passcode/EaglePasscodeGalleryCatalog.swift")).read_text() == (
    "import Foundation\n\n"
    "/// Validates one passcode repository catalog after transport status/size checks.\n"
    "nonisolated enum EaglePasscodeGalleryCatalog {\n"
    "    static func decode(_ data: Data, baseURL: URL) throws -> PasscodeRepoData {\n"
    + parse_body + "    }\n}\n"
)
expected_store = prior_store[:parse_start] + (
    "        return try EaglePasscodeGalleryCatalog.decode(\n"
    "            data,\n"
    "            baseURL: url.deletingLastPathComponent()\n"
    "        )\n"
) + prior_store[parse_end:]
preview_start = expected_store.index("        guard let http = response as? HTTPURLResponse, http.statusCode == 200,\n")
preview_end = expected_store.index("    }\n\n    func isDownloading", preview_start)
preview_body = expected_store[preview_start:preview_end]
assert "data.count <= 512 * 1024" in preview_body and "SHA256.hash(data: data)" in preview_body
expected_store = expected_store[:preview_start] + (
    "        return try EaglePasscodeGalleryPayload.previewHTML(\n"
    "            data,\n"
    "            statusCode: (response as? HTTPURLResponse)?.statusCode,\n"
    "            expectedBytes: expectedBytes,\n"
    "            expectedSHA: expectedSHA\n"
    "        )\n"
) + expected_store[preview_end:]
package_start = expected_store.index("        guard data.count == expectedBytes,\n")
package_end = expected_store.index("        let dest = FileManager.default.urls", package_start)
package_body = expected_store[package_start:package_end]
assert "data.count <= 50 * 1024 * 1024" in package_body and "SHA256.hash(data: data)" in package_body
expected_store = expected_store[:package_start] + (
    "        try EaglePasscodeGalleryPayload.validatePackage(\n"
    "            data,\n"
    "            expectedBytes: expectedBytes,\n"
    "            expectedSHA: expectedSHA\n"
    "        )\n"
) + expected_store[package_end:]
expected_store = expected_store.replace("import CryptoKit\n", "")
SAVED_COLLECTION = '''    /// The collection as it was the last time, until the server answers. Only Eagle's own is kept.
    private func saved(_ urlString: String) -> PasscodeRepoData? {
        guard urlString == defaultPasscodeRepoURL, let url = URL(string: urlString),
              let file = transport.savedCatalogURL(), let data = try? Data(contentsOf: file),
              data.count <= 1024 * 1024 else { return nil }
        return try? EaglePasscodeGalleryCatalog.decode(data, baseURL: url.deletingLastPathComponent())
    }

'''
KEEP_COLLECTION = '''        if urlString == defaultPasscodeRepoURL, let file = transport.savedCatalogURL() {
            try? FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try? data.write(to: file, options: .atomic)
        }
        return repo
'''
# The catalog owner now rejects responses from an older overlapping refresh.
for old, new in (
    ("    private let transport: EaglePasscodeGalleryTransport\n",
     "    private let transport: EaglePasscodeGalleryTransport\n    private var refreshGeneration: UInt64 = 0\n"),
    ("    func refreshRepos(forceRefresh: Bool = false) async {\n",
     "    func refreshRepos(forceRefresh: Bool = false) async {\n"
     "        refreshGeneration &+= 1\n        let generation = refreshGeneration\n"),
    ("            for await (url, result) in group {\n",
     "            for await (url, result) in group {\n"
     "                // Ignore an older request after a newer refresh changed the\n"
     "                // displayed catalog, including New Items observations.\n"
     "                guard generation == refreshGeneration else { continue }\n"),
    # Eagle's own collection is kept, to open the gallery with while the server answers.
    ("data: previous[$0] ?? nil)", "data: (previous[$0] ?? nil) ?? saved($0))"),
    ("    private func fetchRepo(_ urlString: String", SAVED_COLLECTION + "    private func fetchRepo(_ urlString: String"),
    ("        return try EaglePasscodeGalleryCatalog.decode(\n            data,\n            baseURL: url.deletingLastPathComponent()\n        )\n",
     "        let repo = try EaglePasscodeGalleryCatalog.decode(\n            data,\n            baseURL: url.deletingLastPathComponent()\n        )\n"
     + KEEP_COLLECTION),
):
    assert expected_store.count(old) == 1, old
    expected_store = expected_store.replace(old, new, 1)
assert expected_store == project_previous_project_banner((root / store_path).read_text())
payload = (root / app_source_path("EagleCore/Passcode/EaglePasscodeGalleryPayload.swift")).read_text()
assert "Data(SHA256.hash(data: data))" in payload
assert payload.count("Data(SHA256.hash(data: data))") == 2
screen = "lara/views/tweaks/passcode/PasscodeRepoView.swift"
before = subprocess.check_output(["git", "show", f"5c7a6f1:{screen}"], cwd=root, text=True)
changed = before.replace("PasscodeGalleryManager", "EaglePasscodeGalleryStore").replace("LaraL10n", "EagleLocalization")
# Keep the repository screen exact; its transport is unchanged.
assert changed == project_previous_project_banner((root / app_source_path(screen.removeprefix("lara/"))).read_text())

# The styles are drawn from the store, and their animations only after it has checked them.
explore = (root / app_source_path("views/tweaks/passcode/PasscodeExploreView.swift")).read_text()
assert explore.count("gallery.previewURL(for:") == 2
assert explore.count("try? await gallery.animatedPreviewHTML(for: chosen)") == 1
assert "URLSession" not in explore and "PasscodeGalleryManager" not in explore

# PasscodeView now has restore and explicit result-state controls. Protect its
# gallery transport contract without tying that UI to an older full-file image.
passcode = (root / app_source_path("views/tweaks/passcode/PasscodeView.swift")).read_text()
assert "@ObservedObject private var styleGallery = EaglePasscodeGalleryStore.shared" in passcode
assert "await styleGallery.loadThemes()" in passcode
assert "EaglePasscodeCarousel(styles: styles, chosen: chosen, gallery: styleGallery) {" in passcode
assert "EagleApplyButtonStyle(busy: styleGallery.isDownloading(style))" in passcode
assert ".disabled(styleGallery.isDownloading(style) || processing || passcodeThemeManager.isApplying)" in passcode
use_style = passcode.split("    private func useStyle(", 1)[1].split("    func handleFileImport(", 1)[0]
assert "let url = try await styleGallery.downloadAndImport(theme)" in use_style
assert use_style.index("await styleGallery.downloadAndImport(theme)") < use_style.index("importPassthmFile(url: url, styleName: theme.displayName)")
assert "guard styleLoadID == requestID, !processing && !passcodeThemeManager.isApplying else { return }" in use_style
assert "URLSession.shared" not in passcode and "PasscodeGalleryManager" not in passcode

home = (root / app_source_path("views/new/EagleHomeView.swift")).read_text()
assert home.count("""            .task {
                EagleGalleryWarmUp.start()
                // Leaving Home does not cut them off.
                Task {
                    await EagleWallpaperGalleryStore.shared.load()
                    await EaglePasscodeGalleryStore.shared.loadThemes()
                }
            }""") == 1
assert "PasscodeGalleryManager" not in home

swift = r'''
import Foundation
import CryptoKit

@MainActor final class EagleNewItems {
    enum Kind { case passcode }
    static let shared = EagleNewItems()
    func observe(_ kind: Kind, ids: [String]) {}
}

actor Recorder {
    var requests: [URLRequest] = []
    var packages: [URL] = []
    var corruptPreview = false
    let html = "<html>preview</html>"
    func corrupt() { corruptPreview = true }
    func request(_ request: URLRequest) -> (Data, URLResponse) {
        requests.append(request)
        let url = request.url!
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        if url.path.hasSuffix(".json") {
            let digest = Data(SHA256.hash(data: Data(html.utf8))).map { String(format: "%02x", $0) }.joined()
            let catalog = """
            {"schemaVersion":1,"repo_name":"Fixture","themes":[{
            "id":"fixture","name":"Fixture","names":{"en":"English fixture","es":"Tema de prueba"},"preview":"https://example.test/preview.png",
            "url":"https://example.test/theme.passthm","sha256":"\(String(repeating: "a", count: 64))","byteCount":1,
            "demoURL":"https://raw.githubusercontent.com/leonardob8777-bit/Eagle-Gallery/main/passcode/live/fixture.html",
            "demoSha256":"\(digest)","demoByteCount":\(html.utf8.count)}]}
            """
            return (Data(catalog.utf8), response)
        }
        return (Data((corruptPreview ? "<html>INVALID</html>" : html).utf8), response)
    }
    func package(_ url: URL) -> (Data, URLResponse) {
        packages.append(url)
        return (Data(), HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: nil)!)
    }
    func snapshot() -> ([URLRequest], [URL]) { (requests, packages) }
}

@main struct Checks {
    @MainActor static func main() async throws {
        let recorder = Recorder()
        let transport = EaglePasscodeGalleryTransport(
            requestData: { await recorder.request($0) },
            urlData: { await recorder.package($0) }
        )
        let manager = EaglePasscodeGalleryStore(transport: transport)
        await manager.refreshRepos(forceRefresh: true)
        precondition(manager.loadError == nil && manager.themes.count == 1 && !manager.isLoading)
        let theme = manager.themes[0]
        let previousLanguage = UserDefaults.standard.object(forKey: EagleLanguage.storageKey)
        defer { UserDefaults.standard.set(previousLanguage, forKey: EagleLanguage.storageKey) }
        UserDefaults.standard.set("es", forKey: EagleLanguage.storageKey)
        precondition(theme.displayName == "Tema de prueba")
        UserDefaults.standard.set("en", forKey: EagleLanguage.storageKey)
        precondition(theme.displayName == "English fixture")
        let html = try await manager.animatedPreviewHTML(for: theme)
        precondition(html == "<html>preview</html>")
        await recorder.corrupt()
        do {
            _ = try await manager.animatedPreviewHTML(for: theme)
            preconditionFailure("Corrupt preview accepted")
        } catch { precondition((error as NSError).code == CocoaError.fileReadCorruptFile.rawValue) }
        do {
            _ = try await manager.downloadAndImport(theme)
            preconditionFailure("503 package accepted")
        } catch { precondition((error as? URLError)?.code == .badServerResponse) }
        precondition(!manager.isDownloading(theme))
        let (requests, packages) = await recorder.snapshot()
        precondition(requests.count == 3 && packages.map(\.absoluteString) == ["https://example.test/theme.passthm"])
        precondition(requests[0].url?.absoluteString == defaultPasscodeRepoURL)
        precondition(requests[0].cachePolicy == .reloadIgnoringLocalCacheData)
        precondition(requests[1].timeoutInterval == 30 && requests[1].url?.absoluteString == theme.demoURL)
        print("PASS: catalog request, preview verification, corrupt preview rejection, package failure and downloading cleanup")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-passcode-transport-") as directory:
    folder = Path(directory)
    source = folder / "Checks.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Localization/EagleLocalization.swift")),
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeGalleryModels.swift")),
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeGalleryCatalog.swift")),
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeGalleryPayload.swift")),
        str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(root / app_source_path("EagleAdapters/Passcode/EaglePasscodeGalleryTransport.swift")),
        str(root / store_path), str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
print("PASS: manager unchanged outside transport injection; no network or package writes")
