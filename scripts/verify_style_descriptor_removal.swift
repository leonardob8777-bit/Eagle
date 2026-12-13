import Foundation

final class EagleAccessManager {
    static let shared = EagleAccessManager()
    func logmsg(_ message: String) {}
}

@main struct Checks {
    static func main() {
        let base = "/private/var/mobile/Library/Application Support/PRBPosterExtensionDataStore/Extensions/test/descriptors/"
        let removed = base + "removed"
        let missing = base + "missing"
        let denied = base + "denied"
        let unsafe = "/tmp/unrelated"
        var attempted: [String] = []
        let result = CompleteWallpaperStyleEngine.removeTrackedDescriptors(
            paths: [removed, missing, denied, unsafe],
            remove: { url in
                attempted.append(url.path)
                if url.path == missing { throw CocoaError(.fileReadNoSuchFile) }
                if url.path == denied { throw CocoaError(.fileWriteNoPermission) }
            }
        )
        precondition(result.removed == 1)
        precondition(result.unresolvedPaths == [denied, unsafe])
        precondition(attempted == [removed, missing, denied])
        print("PASS: descriptor removal retains denied and unsafe receipts, but retires removed and absent paths")
    }
}
