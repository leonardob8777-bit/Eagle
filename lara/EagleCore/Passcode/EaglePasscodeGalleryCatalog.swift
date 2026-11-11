import Foundation

/// Validates one passcode repository catalog after transport status/size checks.
nonisolated enum EaglePasscodeGalleryCatalog {
    static func decode(_ data: Data, baseURL: URL) throws -> PasscodeRepoData {
        struct RepoJSON: Decodable {
            let schemaVersion: Int
            let repo_name: String
            let repo_author: String?
            let repo_icon: String?
            let themes: [PasscodeGalleryTheme]
        }
        let parsed = try JSONDecoder().decode(RepoJSON.self, from: data)
        guard parsed.schemaVersion == 1, parsed.themes.count <= 1000,
              Set(parsed.themes.map(\.id)).count == parsed.themes.count,
              parsed.themes.allSatisfy({ theme in
                  let idValid = !theme.id.isEmpty &&
                      theme.id.unicodeScalars.allSatisfy({
                          CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-").contains($0)
                      })
                  let previewValid = URL(string: theme.preview, relativeTo: baseURL)?.absoluteURL.scheme == "https"
                  let packageValid: Bool
                  if let package = theme.url,
                     let digest = theme.sha256,
                     let size = theme.byteCount {
                      packageValid = size > 0 && size <= 50 * 1024 * 1024 &&
                          digest.range(of: "^[0-9a-fA-F]{64}$", options: .regularExpression) != nil &&
                          URL(string: package, relativeTo: baseURL)?.absoluteURL.scheme == "https"
                  } else {
                      packageValid = theme.url == nil && theme.sha256 == nil && theme.byteCount == nil
                  }
                  let demoValid: Bool
                  if let demo = theme.demoURL,
                     let digest = theme.demoSha256,
                     let size = theme.demoByteCount,
                     let demoURL = URL(string: demo) {
                      demoValid = size > 0 && size <= 512 * 1024 &&
                          digest.range(of: "^[0-9a-fA-F]{64}$", options: .regularExpression) != nil &&
                          demoURL.scheme == "https" &&
                          demoURL.host == "raw.githubusercontent.com" &&
                          demoURL.path.hasPrefix("/leonardob8777-bit/Eagle-Gallery/main/passcode/live/")
                  } else {
                      demoValid = theme.demoURL == nil && theme.demoSha256 == nil && theme.demoByteCount == nil
                  }
                  let wallpaperValid = theme.wallpaperID.map { value in
                      !value.isEmpty && value.unicodeScalars.allSatisfy({
                          CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-").contains($0)
                      })
                  } ?? true
                  return idValid && previewValid && packageValid && demoValid && wallpaperValid &&
                      (theme.canInstall || theme.hasAnimatedPreview)
              }) else { throw CocoaError(.fileReadCorruptFile) }
        return PasscodeRepoData(name: parsed.repo_name, author: parsed.repo_author, icon: parsed.repo_icon, themes: parsed.themes, baseURL: baseURL)
    }
}
