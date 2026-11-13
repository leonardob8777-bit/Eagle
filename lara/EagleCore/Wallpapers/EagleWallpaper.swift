import Foundation

nonisolated enum EagleWallpaperCatalogLocation {
    static let baseURL = URL(
        string: "https://raw.githubusercontent.com/leonardob8777-bit/Eagle-Gallery/main/"
    )!

    static let catalogURL = baseURL.appendingPathComponent("catalogs/wallpaper-v1.json")
}

nonisolated struct EagleWallpaper: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let description: String?
    /// The name in each interface language ("en", "es", "zh-Hans", "ru", "vi"); English, then `name`, when one is missing.
    let names: [String: String]?
    let url: String
    let preview: String
    let stillPreview: String?
    let motionPreview: String?
    let isBundled: Bool
    let foregroundPreview: String?
    let foregroundSha256: String?
    let foregroundByteCount: Int?
    let sha256: String
    let byteCount: Int
    let minimumIOSMajor: Int
    let authors: String?
    let contest: String?
    /// "personal" for Leonardo's own collection, shown in its own section.
    let collection: String?
    /// False for the passcode styles' companion wallpapers: kept for "Matching wallpaper", left out of
    /// the gallery itself.
    let listed: Bool

    private enum CodingKeys: String, CodingKey {
        case id, name, names, description, url, preview, stillPreview, motionPreview, isBundled, foregroundPreview
        case foregroundSha256, foregroundByteCount, sha256, byteCount
        case minimumIOSMajor, authors, contest, collection, listed
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        names = try container.decodeIfPresent([String: String].self, forKey: .names)
        url = try container.decode(String.self, forKey: .url)
        preview = try container.decode(String.self, forKey: .preview)
        stillPreview = try container.decodeIfPresent(String.self, forKey: .stillPreview)
        motionPreview = try container.decodeIfPresent(String.self, forKey: .motionPreview)
        isBundled = try container.decodeIfPresent(Bool.self, forKey: .isBundled) ?? false
        foregroundPreview = try container.decodeIfPresent(String.self, forKey: .foregroundPreview)
        foregroundSha256 = try container.decodeIfPresent(String.self, forKey: .foregroundSha256)
        foregroundByteCount = try container.decodeIfPresent(Int.self, forKey: .foregroundByteCount)
        sha256 = try container.decode(String.self, forKey: .sha256)
        byteCount = try container.decode(Int.self, forKey: .byteCount)
        minimumIOSMajor = try container.decodeIfPresent(Int.self, forKey: .minimumIOSMajor) ?? 17
        authors = try container.decodeIfPresent(String.self, forKey: .authors)
        contest = try container.decodeIfPresent(String.self, forKey: .contest)
        collection = try container.decodeIfPresent(String.self, forKey: .collection)
        listed = try container.decodeIfPresent(Bool.self, forKey: .listed) ?? true
    }

    var isPersonal: Bool {
        isBundled || collection == "personal"
    }

    var displayName: String {
        if let localized = names?[EagleLocalization.language.rawValue], !localized.isEmpty { return localized }
        // A language the catalog does not cover yet reads the English name, not the Spanish `name`.
        if EagleLocalization.language != .spanish, let english = names?["en"], !english.isEmpty { return english }
        return name
    }

    var authorLine: String {
        // The personal collection is named in the interface language.
        if isPersonal {
            return EagleLocalization.text(en: "Personal collection", es: "Colección personal")
        }
        guard let authors, !authors.isEmpty else {
            return "Eagle"
        }
        return authors
    }

    var isCompatibleWithCurrentIOS: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= minimumIOSMajor
    }

    var previewURL: URL? {
        if isBundled { return bundledURL(preview) }
        return URL(string: preview, relativeTo: EagleWallpaperCatalogLocation.baseURL)?.absoluteURL
    }

    var stillPreviewURL: URL? {
        stillPreview.flatMap { isBundled ? bundledURL($0) : URL(string: $0, relativeTo: EagleWallpaperCatalogLocation.baseURL)?.absoluteURL }
    }

    var motionPreviewURL: URL? {
        motionPreview.flatMap { isBundled ? bundledURL($0) : URL(string: $0, relativeTo: EagleWallpaperCatalogLocation.baseURL)?.absoluteURL }
    }

    var foregroundPreviewURL: URL? {
        foregroundPreview.flatMap { URL(string: $0, relativeTo: EagleWallpaperCatalogLocation.baseURL)?.absoluteURL }
    }

    var downloadURL: URL? {
        if isBundled { return bundledURL(url) }
        return URL(string: url, relativeTo: EagleWallpaperCatalogLocation.baseURL)?.absoluteURL
    }

    private func bundledURL(_ name: String) -> URL? {
        guard !name.isEmpty,
              name == (name as NSString).lastPathComponent,
              name.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-.").contains($0) }),
              let root = Bundle.main.resourceURL else { return nil }
        let resource = root.appendingPathComponent("EaglePrivateWallpapers", isDirectory: true)
            .appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: resource.path) ? resource : nil
    }
}
