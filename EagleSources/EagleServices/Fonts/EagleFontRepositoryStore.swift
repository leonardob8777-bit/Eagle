import Combine
import Foundation

struct EagleFontRepoState: Identifiable {
    let id: String
    let url: String
    var isloading: Bool
    var error: String?
    var data: EagleFontRepoData?

    init(url: String, isloading: Bool, error: String?, data: EagleFontRepoData?) {
        self.id = url
        self.url = url
        self.isloading = isloading
        self.error = error
        self.data = data
    }
}

	struct EagleFontRepoData: Decodable, Identifiable {
	    var id: String { name }
	    let name: String
	    let author: String
	    let icon: String?
	    let fonts: [EagleFontRepoAsset]
	    let emojis: [EagleFontRepoAsset]

	    enum CodingKeys: String, CodingKey {
	        case name = "repo_name"
	        case author = "repo_author"
	        case icon = "repo_icon"
	        case fonts
	        case emojis
	        case emoji
	    }

	    init(from decoder: Decoder) throws {
	        let container = try decoder.container(keyedBy: CodingKeys.self)
	        name = try container.decode(String.self, forKey: .name)
	        author = try container.decode(String.self, forKey: .author)
	        icon = try container.decodeIfPresent(String.self, forKey: .icon)
	        fonts = try container.decodeIfPresent([EagleFontRepoAsset].self, forKey: .fonts) ?? []
	        emojis = try container.decodeIfPresent([EagleFontRepoAsset].self, forKey: .emojis)
	            ?? container.decodeIfPresent([EagleFontRepoAsset].self, forKey: .emoji)
	            ?? []
	    }
	}

struct EagleFontRepoAsset: Decodable, Identifiable {
    var id: String { url }
    let name: String
    let url: String
    let format: String?
    let requiresIOSPreparation: Bool?

    enum CodingKeys: String, CodingKey {
        case name, url, format
        case requiresIOSPreparation = "requires_ios_preparation"
    }
}

private func localfonturl(repo: EagleFontRepoData, font: EagleFontRepoAsset) -> URL? {
    guard let remoteurl = URL(string: font.url) else { return nil }
    let fm = FileManager.default
    let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    let repoDir = docs.appendingPathComponent("FontRepos")
        .appendingPathComponent(sanitizefilename(repo.name))
    return repoDir.appendingPathComponent(remoteurl.lastPathComponent)
}

private func localemojiurl(repo: EagleFontRepoData, emoji: EagleFontRepoAsset) -> URL? {
    guard let remoteurl = URL(string: emoji.url) else { return nil }
    let fm = FileManager.default
    let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    let repoDir = docs.appendingPathComponent("EmojiRepos")
        .appendingPathComponent(sanitizefilename(repo.name))
    return repoDir.appendingPathComponent(remoteurl.lastPathComponent)
}

private func sanitizefilename(_ name: String) -> String {
    let allowed = CharacterSet.alphanumerics.union(.init(charactersIn: "._-"))
    let cleaned = name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
    return String(cleaned)
}

final class EagleFontRepositoryStore: ObservableObject {
    static func localFontURL(repo: EagleFontRepoData, font: EagleFontRepoAsset) -> URL? {
        localfonturl(repo: repo, font: font)
    }

    static func localEmojiURL(repo: EagleFontRepoData, emoji: EagleFontRepoAsset) -> URL? {
        localemojiurl(repo: repo, emoji: emoji)
    }

    @Published var repos: [EagleFontRepoState] = []
    @Published var downloading: Set<String> = []

    private let settings: EagleFontRepositorySettings
    private let defaults: UserDefaults
    private let transport: EagleFontRepositoryTransport
    private var repourls: [String]
    private var pendingdownload: Set<String> = []

    var defaultRepoURL: String { settings.defaultURL }

    func isDefaultRepo(_ url: String) -> Bool { settings.isDefault(url) }

    func requiresIOSPreparation(_ asset: EagleFontRepoAsset) -> Bool {
        guard let source = URL(string: asset.url) else { return true }
        return asset.requiresIOSPreparation == true || transport.requiresIOSPreparation(source)
    }

    func isValidFont(at file: URL, for asset: EagleFontRepoAsset) -> Bool {
        guard let source = URL(string: asset.url) else { return false }
        return (try? transport.validateFile(file, source)) != nil
    }

    init(
        settings: EagleFontRepositorySettings = .current,
        defaults: UserDefaults = .standard,
        transport: EagleFontRepositoryTransport = .live
    ) {
        self.settings = settings
        self.defaults = defaults
        self.transport = transport
        self.repourls = settings.load(from: defaults)
    }

    @MainActor
    func refreshrepos() async {
        let urls = repourls
        repos = urls.map { EagleFontRepoState(url: $0, isloading: true, error: nil, data: nil) }

        await withTaskGroup(of: (String, Result<EagleFontRepoData, Error>).self) { group in
            for url in urls {
                group.addTask {
                    do {
                        let repodata = try await self.fetchrepo(url)
                        return (url, .success(repodata))
                    } catch {
                        return (url, .failure(error))
                    }
                }
            }

            for await (url, result) in group {
                if let idx = repos.firstIndex(where: { $0.url == url }) {
                    repos[idx].isloading = false
                    switch result {
                    case .success(let repodata):
                        repos[idx].data = repodata
                        repos[idx].error = nil
                        let repo = repodata
                        Task {
                            await self.ensurerepofontsdownloaded(repo)
                            _ = await MainActor.run {
                                self.pendingdownload.remove(url)
                            }
                        }
                    case .failure(let error):
                        repos[idx].data = nil
                        repos[idx].error = error.localizedDescription
                    }
                }
            }
        }
    }

    func addrepo(_ urlString: String) async {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, URL(string: trimmed) != nil else { return }
        guard !repourls.contains(trimmed) else { return }
        repourls.append(trimmed)
        settings.save(repourls, to: defaults)
        pendingdownload.insert(trimmed)
        await refreshrepos()
    }

    func removerepo(_ url: String) {
        repourls.removeAll { $0 == url }
        if repourls.isEmpty {
            repourls = [settings.defaultURL]
        }
        settings.save(repourls, to: defaults)
        Task { @MainActor in
            await refreshrepos()
        }
    }

    func dlallfonts(for repoURL: String, repo: EagleFontRepoData? = nil) async {
        let repoData = repo ?? repos.first(where: { $0.url == repoURL })?.data
        guard let repoData else { return }
        for font in repoData.fonts {
            await dlfont(font, repo: repoData)
        }
    }

    func ensurerepofontsdownloaded(_ repo: EagleFontRepoData) async {
        for font in repo.fonts {
            guard let localurl = localfonturl(repo: repo, font: font) else { continue }
            if isValidFont(at: localurl, for: font) { continue }
            await dlfont(font, repo: repo)
        }
    }

    func dlfont(_ font: EagleFontRepoAsset, repo: EagleFontRepoData) async {
        _ = await MainActor.run { downloading.insert(font.url) }
        defer { Task { @MainActor in downloading.remove(font.url) } }

        guard let remoteurl = URL(string: font.url) else { return }
        guard let localurl = localfonturl(repo: repo, font: font) else { return }
        if isValidFont(at: localurl, for: font) { return }

        do {
            let tempurl = try await transport.download(remoteurl)
            defer { try? FileManager.default.removeItem(at: tempurl) }
            try transport.validateFile(tempurl, remoteurl)
            let fm = FileManager.default
            try fm.createDirectory(at: localurl.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: localurl.path) {
                try fm.removeItem(at: localurl)
            }
            try fm.moveItem(at: tempurl, to: localurl)
        } catch {
            await MainActor.run {
                if let idx = repos.firstIndex(where: { $0.data?.name == repo.name }) {
                    repos[idx].error = error.localizedDescription
                }
            }
        }
    }

    func dlemoji(_ emoji: EagleFontRepoAsset, repo: EagleFontRepoData) async {
        _ = await MainActor.run { downloading.insert(emoji.url) }
        defer { Task { @MainActor in downloading.remove(emoji.url) } }

        guard let remoteurl = URL(string: emoji.url) else { return }
        guard let localurl = localemojiurl(repo: repo, emoji: emoji) else { return }
        if isValidFont(at: localurl, for: emoji) { return }

        do {
            let tempurl = try await transport.download(remoteurl)
            defer { try? FileManager.default.removeItem(at: tempurl) }
            try transport.validateFile(tempurl, remoteurl)
            let fm = FileManager.default
            try fm.createDirectory(at: localurl.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: localurl.path) {
                try fm.removeItem(at: localurl)
            }
            try fm.moveItem(at: tempurl, to: localurl)
        } catch {
            await MainActor.run {
                if let idx = repos.firstIndex(where: { $0.data?.name == repo.name }) {
                    repos[idx].error = error.localizedDescription
                }
            }
        }
    }

    private func fetchrepo(_ urlString: String) async throws -> EagleFontRepoData {
        guard let repourl = URL(string: urlString) else {
            throw URLError(.badURL)
        }
        let repodata = try await transport.fetch(repourl)
        return try JSONDecoder().decode(EagleFontRepoData.self, from: repodata)
    }
}
