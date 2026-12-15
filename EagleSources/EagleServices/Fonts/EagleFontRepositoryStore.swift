import Combine
import Darwin
import Foundation

nonisolated enum EagleFontCachePublisher {
    private static func ensureDirectoryWithoutFollowingLink(_ directory: URL) throws {
        var info = stat()
        let status = directory.path.withCString { Darwin.lstat($0, &info) }
        if status == 0 {
            guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            return
        }
        guard errno == ENOENT else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        guard directory.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
    }

    static func publish(
        source: URL, destination: URL,
        validateStaged: (URL) throws -> Void,
        replace: (URL, URL) throws -> Void = { staged, destination in
            let status = staged.path.withCString { from in
                destination.path.withCString { to in Darwin.rename(from, to) }
            }
            guard status == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        }
    ) throws {
        let fm = FileManager.default
        let parent = destination.deletingLastPathComponent()
        // FontRepos/EmojiRepos and the repo directory must be real directories.
        // createDirectory(withIntermediateDirectories:) would follow an existing
        // symlink and stage the download outside Eagle's cache.
        try ensureDirectoryWithoutFollowingLink(parent.deletingLastPathComponent())
        try ensureDirectoryWithoutFollowingLink(parent)
        let stagingDirectory = parent.appendingPathComponent(
            ".eagle-font-stage-" + UUID().uuidString, isDirectory: true
        )
        try fm.createDirectory(at: stagingDirectory, withIntermediateDirectories: false)
        let stageDirectoryFD = stagingDirectory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard stageDirectoryFD >= 0 else {
            let openError = errno
            _ = stagingDirectory.path.withCString { Darwin.rmdir($0) }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(openError))
        }
        defer {
            _ = Darwin.unlinkat(stageDirectoryFD, "payload", 0)
            _ = Darwin.close(stageDirectoryFD)
            _ = stagingDirectory.path.withCString { Darwin.rmdir($0) }
        }
        var sourceInfo = stat()
        guard source.path.withCString({ Darwin.lstat($0, &sourceInfo) }) == 0,
              sourceInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              sourceInfo.st_size > 0,
              sourceInfo.st_size <= EagleFontRepositoryTransport.maximumFontBytes else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let staged = stagingDirectory.appendingPathComponent("payload")
        try fm.copyItem(at: source, to: staged)
        try validateStaged(staged)

        var stagedInfo = stat()
        guard staged.path.withCString({ Darwin.lstat($0, &stagedInfo) }) == 0,
              stagedInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              stagedInfo.st_nlink == 1 else {
            throw CocoaError(.fileWriteInvalidFileName)
        }

        // A rename replaces a symlink entry, not its target. A directory or
        // special file at the cache name is never an acceptable font cache.
        var existing = stat()
        let status = destination.path.withCString { Darwin.lstat($0, &existing) }
        if status == 0 {
            let kind = existing.st_mode & mode_t(S_IFMT)
            guard kind == mode_t(S_IFREG) || kind == mode_t(S_IFLNK) else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
        } else if errno != ENOENT {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        try replace(staged, destination)
    }
}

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
		// Set by the Store after fetching; never accepted from catalog JSON.
		var repositoryURL: String?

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
		repositoryURL = nil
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
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    return EagleFontCacheLocation.destination(
        repo: repo, assetURL: font.url, folder: "FontRepos", documents: docs
    )
}

private func localemojiurl(repo: EagleFontRepoData, emoji: EagleFontRepoAsset) -> URL? {
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    return EagleFontCacheLocation.destination(
        repo: repo, assetURL: emoji.url, folder: "EmojiRepos", documents: docs
    )
}

enum EagleFontCacheLocation {
    static func destination(
        repo: EagleFontRepoData, assetURL: String, folder: String, documents: URL
    ) -> URL? {
        guard let remoteURL = URL(string: assetURL) else { return nil }
        let filename = remoteURL.lastPathComponent
        let repositoryName = sanitizefilename(repo.name)
        guard !filename.isEmpty, filename != ".", filename != "..",
              !filename.contains("/"), !filename.contains("\\"),
              filename.rangeOfCharacter(from: .controlCharacters) == nil,
              !repositoryName.isEmpty, repositoryName != ".", repositoryName != ".." else {
            return nil
        }
        let root = documents.appendingPathComponent(folder, isDirectory: true)
        let repoDir = root.appendingPathComponent(repositoryName, isDirectory: true)
        let destination = repoDir.appendingPathComponent(filename)
        guard repoDir.standardizedFileURL.deletingLastPathComponent() == root.standardizedFileURL,
              destination.standardizedFileURL.deletingLastPathComponent() == repoDir.standardizedFileURL else {
            return nil
        }
        return destination
    }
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
    private let publishDownloadedFile: (URL, URL, (URL) throws -> Void) throws -> Void
    private var repourls: [String]
    private var pendingdownload: Set<String> = []
    private var refreshGeneration = 0
    private var repositoryRemovalEpochs: [String: UInt64] = [:]
    private var activeDownloadPaths: Set<String> = []
    private var downloadURLCounts: [String: Int] = [:]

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
        transport: EagleFontRepositoryTransport = .live,
        publishDownloadedFile: @escaping (URL, URL, (URL) throws -> Void) throws -> Void = {
            source, destination, validateStaged in
            try EagleFontCachePublisher.publish(
                source: source, destination: destination, validateStaged: validateStaged
            )
        }
    ) {
        self.settings = settings
        self.defaults = defaults
        self.transport = transport
        self.publishDownloadedFile = publishDownloadedFile
        self.repourls = settings.load(from: defaults)
    }

    @MainActor
    func refreshrepos() async {
        refreshGeneration &+= 1
        let generation = refreshGeneration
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
                // A newer refresh may have finished while this request was in flight.
                guard generation == refreshGeneration else { continue }
                if let idx = repos.firstIndex(where: { $0.url == url }) {
                    repos[idx].isloading = false
                    switch result {
                    case .success(let repodata):
                        repos[idx].data = repodata
                        repos[idx].error = nil
                        let repo = repodata
                        Task { @MainActor in
                            guard generation == self.refreshGeneration else { return }
                            await self.ensurerepofontsdownloaded(repo, generation: generation)
                            guard generation == self.refreshGeneration else { return }
                            self.pendingdownload.remove(url)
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
        repositoryRemovalEpochs[url, default: 0] &+= 1
        if repourls.isEmpty {
            repourls = [settings.defaultURL]
        }
        // Invalidate in-flight catalog responses immediately; the replacement
        // refresh is scheduled below and may not start until the next turn.
        refreshGeneration &+= 1
        settings.save(repourls, to: defaults)
        Task { @MainActor in
            await refreshrepos()
        }
    }

    func dlallfonts(for repoURL: String, repo: EagleFontRepoData? = nil) async {
        guard var repoData = repo ?? repos.first(where: { $0.url == repoURL })?.data else { return }
        repoData.repositoryURL = repoURL
        for font in repoData.fonts {
            await dlfont(font, repo: repoData)
        }
    }

    private func downloadEpoch(for repo: EagleFontRepoData) -> (url: String, epoch: UInt64)? {
        guard let url = repo.repositoryURL else { return nil }
        return (url, repositoryRemovalEpochs[url, default: 0])
    }

    private func mayPublishDownload(_ epoch: (url: String, epoch: UInt64)?) -> Bool {
        guard let epoch else { return true }
        return repourls.contains(epoch.url) &&
            repositoryRemovalEpochs[epoch.url, default: 0] == epoch.epoch
    }

    func ensurerepofontsdownloaded(_ repo: EagleFontRepoData, generation: Int? = nil) async {
        for font in repo.fonts {
            if let generation, generation != refreshGeneration { return }
            guard let localurl = localfonturl(repo: repo, font: font) else { continue }
            if isValidFont(at: localurl, for: font) { continue }
            await dlfont(font, repo: repo)
        }
    }

    func dlfont(_ font: EagleFontRepoAsset, repo: EagleFontRepoData) async {
        let epoch = downloadEpoch(for: repo)
        guard mayPublishDownload(epoch) else { return }
        guard let destination = localfonturl(repo: repo, font: font)?.standardizedFileURL.path,
              beginDownload(font.url, destination: destination) else { return }
        defer { endDownload(font.url, destination: destination) }
        await downloadFont(font, repo: repo, epoch: epoch)
    }

    @MainActor
    private func beginDownload(_ url: String, destination: String) -> Bool {
        guard !activeDownloadPaths.contains(destination) else { return false }
        activeDownloadPaths.insert(destination)
        downloadURLCounts[url, default: 0] += 1
        downloading.insert(url)
        return true
    }

    @MainActor
    private func endDownload(_ url: String, destination: String) {
        _ = activeDownloadPaths.remove(destination)
        let remaining = (downloadURLCounts[url] ?? 1) - 1
        if remaining > 0 {
            downloadURLCounts[url] = remaining
        } else {
            _ = downloadURLCounts.removeValue(forKey: url)
            _ = downloading.remove(url)
        }
    }

    @MainActor
    private func repositoriesContaining(_ assetURL: String, name: String, emoji: Bool) -> Set<String> {
        Set(repos.compactMap { state in
            guard let data = state.data, data.name == name,
                  (emoji ? data.emojis : data.fonts).contains(where: { $0.url == assetURL }) else {
                return nil
            }
            return state.url
        })
    }

    @MainActor
    private func recordDownloadFailure(
        _ error: Error,
        in originalRepositories: Set<String>,
        assetURL: String,
        name: String,
        emoji: Bool
    ) {
        for index in repos.indices {
            let state = repos[index]
            guard originalRepositories.contains(state.url),
                  let data = state.data, data.name == name,
                  (emoji ? data.emojis : data.fonts).contains(where: { $0.url == assetURL }) else {
                continue
            }
            repos[index].error = error.localizedDescription
        }
    }

    private func downloadFont(
        _ font: EagleFontRepoAsset, repo: EagleFontRepoData,
        epoch: (url: String, epoch: UInt64)?
    ) async {
        guard let remoteurl = URL(string: font.url) else { return }
        guard let localurl = localfonturl(repo: repo, font: font) else { return }
        if isValidFont(at: localurl, for: font) { return }
        let originalRepositories = repositoriesContaining(font.url, name: repo.name, emoji: false)

        do {
            let tempurl = try await transport.download(remoteurl)
            defer { try? FileManager.default.removeItem(at: tempurl) }
            guard mayPublishDownload(epoch) else { return }
            try transport.validateFile(tempurl, remoteurl)
            guard mayPublishDownload(epoch) else { return }
            try publishDownloadedFile(tempurl, localurl) { staged in
                try transport.validateFile(staged, remoteurl)
            }
        } catch {
            await MainActor.run {
                recordDownloadFailure(error, in: originalRepositories,
                                      assetURL: font.url, name: repo.name, emoji: false)
            }
        }
    }

    func dlemoji(_ emoji: EagleFontRepoAsset, repo: EagleFontRepoData) async {
        let epoch = downloadEpoch(for: repo)
        guard mayPublishDownload(epoch) else { return }
        guard let destination = localemojiurl(repo: repo, emoji: emoji)?.standardizedFileURL.path,
              beginDownload(emoji.url, destination: destination) else { return }
        defer { endDownload(emoji.url, destination: destination) }
        await downloadEmoji(emoji, repo: repo, epoch: epoch)
    }

    private func downloadEmoji(
        _ emoji: EagleFontRepoAsset, repo: EagleFontRepoData,
        epoch: (url: String, epoch: UInt64)?
    ) async {
        guard let remoteurl = URL(string: emoji.url) else { return }
        guard let localurl = localemojiurl(repo: repo, emoji: emoji) else { return }
        if isValidFont(at: localurl, for: emoji) { return }
        let originalRepositories = repositoriesContaining(emoji.url, name: repo.name, emoji: true)

        do {
            let tempurl = try await transport.download(remoteurl)
            defer { try? FileManager.default.removeItem(at: tempurl) }
            guard mayPublishDownload(epoch) else { return }
            try transport.validateFile(tempurl, remoteurl)
            guard mayPublishDownload(epoch) else { return }
            try publishDownloadedFile(tempurl, localurl) { staged in
                try transport.validateFile(staged, remoteurl)
            }
        } catch {
            await MainActor.run {
                recordDownloadFailure(error, in: originalRepositories,
                                      assetURL: emoji.url, name: repo.name, emoji: true)
            }
        }
    }

    private func fetchrepo(_ urlString: String) async throws -> EagleFontRepoData {
        guard let repourl = URL(string: urlString) else {
            throw URLError(.badURL)
        }
        let repodata = try await transport.fetch(repourl)
        var repo = try JSONDecoder().decode(EagleFontRepoData.self, from: repodata)
        repo.repositoryURL = urlString
        return repo
    }
}
