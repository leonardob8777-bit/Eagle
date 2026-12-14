import Foundation

nonisolated struct UIImage {
    init?(data: Data) { return nil }
}

nonisolated enum EagleFileImagePreviewDecoder {
    static func decode(_ data: Data) -> UIImage? { UIImage(data: data) }
}

@main struct Checks {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let limit = 2 * 1024 * 1024
        var cases = 0
        for size in [0, 12, limit - 1, limit, limit + 64] {
            let url = root.appendingPathComponent("file-\(size).txt")
            let original = Data(repeating: 65, count: size)
            try original.write(to: url)
            let item = EagleFileItem(path: url.path, isdir: false)
            let loaded = EagleFilePreviewLoader.load(
                item: item, readsSandbox: true,
                readData: { path, maximum in
                    EagleFileReader.read(path: path, readsSandbox: true, maximumSize: maximum,
                                         outsideRead: { _, _ in fatalError("Unexpected native read") })
                },
                prepareMedia: { _, _ in fatalError("Unexpected media copy") },
                unreadableDetails: { _ in "" },
                fileSize: { EagleFileReader.sandboxFileSize(path: $0) }
            )
            var editor = EagleFileEditor()
            editor.receive(text: loaded.text, editable: loaded.editable)
            let began = editor.beginEditing()
            precondition(began == (size <= limit))
            var writes = 0
            let result = editor.save(path: url.path) { data in
                writes += 1
                do { try data.write(to: url, options: .atomic); return true }
                catch { return false }
            }
            if size > limit {
                precondition(result == .editUnavailable && writes == 0)
                if case let .text(display, editable) = loaded.preview {
                    precondition(!editable && display.contains("Editing is disabled."))
                } else { preconditionFailure("Expected a read-only preview") }
            } else {
                precondition(result == .saved && writes == 1)
                if size == 0 { precondition(editor.text.isEmpty) }
            }
            let after = try Data(contentsOf: url)
            precondition(after == original, "An unchanged save lost original data")
            cases += 1
        }
        for expectedSize: Int64? in [nil, -1, 100, 0] {
            let data = Data("partial".utf8)
            let loaded = EagleFilePreviewLoader.load(
                item: EagleFileItem(path: "/simulated/short.txt", isdir: false), readsSandbox: false,
                readData: { _, _ in data }, prepareMedia: { _, _ in nil },
                unreadableDetails: { _ in "" }, fileSize: { _ in expectedSize }
            )
            precondition(!loaded.editable)
            var editor = EagleFileEditor()
            editor.receive(text: loaded.text, editable: loaded.editable)
            precondition(!editor.beginEditing())
            precondition(editor.save(path: "/unused", write: { _ in fatalError("Read-only content was written") }) == .editUnavailable)
            cases += 1
        }
        var notEditing = EagleFileEditor()
        notEditing.receive(text: "original", editable: true)
        precondition(notEditing.save(path: "/unused", write: { _ in fatalError("Inactive editor was written") }) == .editUnavailable)
        print("PASS: \(cases) completeness/size cases, unchanged empty save, exact-limit editing, blocked truncated/unknown/short reads and inactive saves; real scratch files, no native/device access")
    }
}
