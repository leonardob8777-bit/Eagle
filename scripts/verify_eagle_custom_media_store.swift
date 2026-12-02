import Foundation

@main
enum MediaStoreChecks {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("eagle-media-check-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = EagleCustomMediaDiskStore(root: root)
        let thumbnail = Data([0xff, 0xd8, 0xff, 0xd9])
        let first = try store.save(
            data: Data([1, 2, 3]), temporaryFile: nil, thumbnail: thumbnail,
            format: .png, pixelWidth: 10, pixelHeight: 10,
            duration: nil, for: .dock
        )
        let initialIDs = try store.load().map(\.id)
        let verified = try store.verifiedMediaURL(for: first)
        precondition(initialIDs == [first.id])
        precondition(verified == store.mediaURL(for: first))

        var edit = first.edit
        edit.scale = 2
        edit.offsetX = -0.5
        let updated = try store.updateEdit(id: first.id, edit: edit)
        precondition(updated.first?.edit == edit)
        precondition((try? store.verifiedMediaURL(for: first)) == nil,
                     "A stale edit must not authorize a native read")
        var bad = edit
        bad.scale = .infinity
        precondition((try? store.updateEdit(id: first.id, edit: bad)) == nil)
        let savedEdit = try store.load().first?.edit
        precondition(savedEdit == edit)

        let media = store.mediaURL(for: first)
        try FileManager.default.removeItem(at: media)
        try FileManager.default.createSymbolicLink(at: media, withDestinationURL: root)
        precondition((try? store.load()) == nil, "Symlinked media must be rejected")
        try FileManager.default.removeItem(at: media)
        try Data([1, 2, 3]).write(to: media)

        let second = try store.save(
            data: Data([4, 5, 6]), temporaryFile: nil, thumbnail: thumbnail,
            format: .jpeg, pixelWidth: 20, pixelHeight: 20,
            duration: nil, for: .island
        )
        let remaining = try store.delete(id: first.id)
        precondition(remaining.map(\.id) == [second.id])
        precondition(!FileManager.default.fileExists(atPath: media.path))
        let finalIDs = try store.load().map(\.id)
        precondition(finalIDs == [second.id])
        print("PASS: custom media persistence, edits, stale authorization, symlink rejection and selective deletion")
    }
}
