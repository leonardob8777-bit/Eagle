import Foundation

final class EagleAccessManager {
    static let shared = EagleAccessManager()
    func logmsg(_ message: String) {}
}

@main struct Checks {
    static func main() {
        let base = "/private/var/mobile/Containers/Data/Application/00000000-0000-0000-0000-000000000001/Library/Application Support/PRBPosterExtensionDataStore/61/Extensions/test/descriptors/"
        let removed = base + "removed"
        let missing = base + "missing"
        let denied = base + "denied"
        let unsafe = "/tmp/unrelated"
        let fakeStore = "/private/var/tmp/00000000-0000-0000-0000-000000000001/Library/Application Support/PRBPosterExtensionDataStore/61/Extensions/test/descriptors/fake"
        var attempted: [String] = []
        let result = CompleteWallpaperStyleEngine.removeTrackedDescriptors(
            paths: [removed, missing, denied, unsafe, fakeStore],
            remove: { url in
                attempted.append(url.path)
                if url.path == missing { throw CocoaError(.fileReadNoSuchFile) }
                if url.path == denied { throw CocoaError(.fileWriteNoPermission) }
            }
        )
        precondition(result.removed == 1)
        precondition(result.unresolvedPaths == [denied, unsafe, fakeStore])
        precondition(attempted == [removed, missing, denied])
        print("PASS: descriptor removal retains denied and unsafe receipts, but retires removed and absent paths")
    }
}
