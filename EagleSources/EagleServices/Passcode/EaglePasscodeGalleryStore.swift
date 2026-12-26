//
//  EaglePasscodeGalleryStore.swift
//  Eagle
//
//  Created by neonmodder123 on 20/05/2026.
//

import Foundation
import SwiftUI
import Combine

@MainActor
final class EaglePasscodeGalleryStore: ObservableObject {
    static let shared = EaglePasscodeGalleryStore()

    @Published var repos: [PasscodeRepoState] = []
    @Published var downloading: Set<String> = []

    private let repoURLs = [defaultPasscodeRepoURL]
    private let transport: EaglePasscodeGalleryTransport
    private var refreshGeneration: UInt64 = 0

    init(transport: EaglePasscodeGalleryTransport = .live) {
        self.transport = transport
    }

    var allThemes: [PasscodeGalleryTheme] { repos.flatMap { $0.data?.themes ?? [] } }
    var themes: [PasscodeGalleryTheme] { allThemes }
    var isLoading: Bool { repos.contains { $0.isLoading } }
    var loadError: String? { repos.first { $0.error != nil }?.error }

    func previewURL(for theme: PasscodeGalleryTheme) -> URL? {
        guard let repoData = repos.first(where: { $0.data?.themes.contains(where: { $0.id == theme.id }) == true })?.data else { return nil }
        if theme.preview.hasPrefix("http") { return URL(string: theme.preview) }
        return repoData.baseURL.appendingPathComponent(theme.preview)
    }

    func downloadURL(for theme: PasscodeGalleryTheme) -> URL? {
        guard let package = theme.url else { return nil }
        guard let repoData = repos.first(where: { $0.data?.themes.contains(where: { $0.id == theme.id }) == true })?.data else { return nil }
        return URL(string: package, relativeTo: repoData.baseURL)?.absoluteURL
    }

    func animatedPreviewHTML(for theme: PasscodeGalleryTheme) async throws -> String {
        guard let rawURL = theme.demoURL,
              let expectedBytes = theme.demoByteCount,
              let expectedSHA = theme.demoSha256,
              let url = URL(string: rawURL), url.scheme == "https",
              url.host == "raw.githubusercontent.com",
              url.path.hasPrefix("/leonardob8777-bit/Eagle-Gallery/main/passcode/live/") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        let (data, response) = try await transport.requestData(request)
        return try EaglePasscodeGalleryPayload.previewHTML(
            data,
            statusCode: (response as? HTTPURLResponse)?.statusCode,
            expectedBytes: expectedBytes,
            expectedSHA: expectedSHA
        )
    }

    func isDownloading(_ theme: PasscodeGalleryTheme) -> Bool { downloading.contains(theme.id) }

    func loadThemes(forceRefresh: Bool = false) async {
        await refreshRepos(forceRefresh: forceRefresh)
    }

    func refreshRepos(forceRefresh: Bool = false) async {
        refreshGeneration &+= 1
        let generation = refreshGeneration
        let previous = Dictionary(uniqueKeysWithValues: repos.map { ($0.url, $0.data) })
        repos = repoURLs.map {
            PasscodeRepoState(url: $0, isLoading: true, error: nil, data: (previous[$0] ?? nil) ?? saved($0))
        }

        await withTaskGroup(of: (String, Result<PasscodeRepoData, Error>).self) { group in
            for url in repoURLs {
                group.addTask {
                    do {
                        return (url, .success(try await self.fetchRepo(url, forceRefresh: forceRefresh)))
                    } catch {
                        return (url, .failure(error))
                    }
                }
            }
            for await (url, result) in group {
                // Ignore an older request after a newer refresh changed the
                // displayed catalog, including New Items observations.
                guard generation == refreshGeneration else { continue }
                guard let idx = repos.firstIndex(where: { $0.url == url }) else { continue }
                repos[idx].isLoading = false
                switch result {
                case .success(let data):
                    repos[idx].data = data
                    // Only the Eagle Gallery: a repository someone adds is not news from Eagle.
                    if url == defaultPasscodeRepoURL {
                        EagleNewItems.shared.observe(.passcode, ids: data.themes.map(\.id))
                    }
                case .failure(let error): repos[idx].error = error.localizedDescription
                }
            }
        }
    }

    func downloadAndImport(_ theme: PasscodeGalleryTheme) async throws -> URL {
        guard let fileURL = downloadURL(for: theme),
              let expectedBytes = theme.byteCount,
              let expectedSHA = theme.sha256 else { throw URLError(.badURL) }
        downloading.insert(theme.id)
        defer { downloading.remove(theme.id) }
        let (data, response) = try await transport.urlData(fileURL)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        try EaglePasscodeGalleryPayload.validatePackage(
            data,
            expectedBytes: expectedBytes,
            expectedSHA: expectedSHA
        )
        let dest = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(theme.id + ".passthm")
        try data.write(to: dest, options: .atomic)
        return dest
    }

    /// The collection as it was the last time, until the server answers. Only Eagle's own is kept.
    private func saved(_ urlString: String) -> PasscodeRepoData? {
        guard urlString == defaultPasscodeRepoURL, let url = URL(string: urlString),
              let file = transport.savedCatalogURL(), let data = try? Data(contentsOf: file),
              data.count <= 1024 * 1024 else { return nil }
        return try? EaglePasscodeGalleryCatalog.decode(data, baseURL: url.deletingLastPathComponent())
    }

    private func fetchRepo(_ urlString: String, forceRefresh: Bool = false) async throws -> PasscodeRepoData {
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        if forceRefresh { req.cachePolicy = .reloadIgnoringLocalCacheData }
        let (data, response) = try await transport.requestData(req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              data.count <= 1024 * 1024 else { throw URLError(.badServerResponse) }
        let repo = try EaglePasscodeGalleryCatalog.decode(
            data,
            baseURL: url.deletingLastPathComponent()
        )
        if urlString == defaultPasscodeRepoURL, let file = transport.savedCatalogURL() {
            try? FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try? data.write(to: file, options: .atomic)
        }
        return repo
    }
}
