import Foundation
import UniformTypeIdentifiers

// This stub controls decoder success, rather than testing UIKit on the host.
nonisolated struct UIImage {
    let data: Data
    init?(data: Data) {
        guard data == Data("decoded-image-fixture".utf8) else { return nil }
        self.data = data
    }
}

nonisolated enum EagleFileImagePreviewDecoder {
    static func decode(_ data: Data) -> UIImage? { UIImage(data: data) }
}

typealias santanderitem = EagleFileItem
typealias santanderloadedfile = EagleLoadedFile

nonisolated class PreviewFixture {
    let data: Data?
    let mediaURL: URL?
    var calls: [String] = []

    init(data: Data?, mediaURL: URL?) {
        self.data = data
        self.mediaURL = mediaURL
    }

    func read(path: String, maximum: Int, sandbox: Bool) -> Data? {
        calls.append("read:\(sandbox):\(path):\(maximum)")
        return data.map { Data($0.prefix(maximum)) }
    }

    func prepare(item: EagleFileItem, maximum: Int64, sandbox: Bool) -> URL? {
        calls.append("media:\(sandbox):\(item.path):\(maximum)")
        return mediaURL
    }

    func details(path: String) -> String {
        calls.append("details:\(path)")
        return "Readable: no"
    }

    func readdata(path: String, readsbx: Bool, max: Int) -> Data? {
        read(path: path, maximum: max, sandbox: readsbx)
    }

    func preparetemp(item: EagleFileItem, readsbx: Bool, maxbytes: Int64) -> URL? {
        prepare(item: item, maximum: maxbytes, sandbox: readsbx)
    }

    func read(path: String, readsSandbox: Bool, maximumSize: Int) -> Data? {
        read(path: path, maximum: maximumSize, sandbox: readsSandbox)
    }

    func prepareTemporary(item: EagleFileItem, readsSandbox: Bool, maximumSize: Int64) -> URL? {
        prepare(item: item, maximum: maximumSize, sandbox: readsSandbox)
    }

    func unreadabledetails(path: String) -> String { details(path: path) }
    func sbxfilesize(path: String) -> Int64? {
        calls.append("size:" + path)
        return data.map { Int64($0.count) }
    }
    func vfs_filesize(_ path: String) -> Int64 {
        calls.append("size:" + path)
        return data.map { Int64($0.count) } ?? -1
    }

}

// Extracted reference and current binding methods call these instance methods.
// Each fixture keeps its own independent call log.
nonisolated final class LegacyPreview: PreviewFixture {}
nonisolated final class BoundPreview: PreviewFixture {}

nonisolated func snapshot(_ result: EagleLoadedFile) -> String {
    let content: String
    switch result.preview {
    case .loading: content = "loading"
    case let .text(value, editable): content = "text:\(editable):\(value)"
    case let .image(value): content = "image:\(value.data.base64EncodedString())"
    case let .media(url): content = "media:\(url.absoluteString)"
    case let .error(message): content = "error:\(message)"
    }
    return "\(content)|\(result.text)|\(result.editable)"
}

@main struct Checks {
    static func main() throws {
        let media = URL(fileURLWithPath: "/fixture/preview.mov")
        let binaryPlist = try PropertyListSerialization.data(
            fromPropertyList: ["value": "existing", "enabled": true], format: .binary, options: 0
        )
        let samples: [(String, Data?, URL?)] = [
            ("photo.PNG", Data("decoded-image-fixture".utf8), nil),
            ("broken.jpg", Data("fallback text".utf8), nil),
            ("missing.heic", nil, nil),
            ("movie.mp4", nil, media),
            ("sound.opus", nil, media),
            ("broken.mov", Data("media fallback".utf8), nil),
            ("missing.mkv", nil, nil),
            ("notes.txt", Data("Hello, Eagle 👋\nsecond line".utf8), nil),
            ("empty", Data(), nil),
            ("settings.plist", binaryPlist, nil),
            ("binary.bin", Data([0, 1, 2, 3, 0, 4]), nil),
            ("missing.txt", nil, nil),
        ]
        var cases = 0
        for sandbox in [true, false] {
            for (name, data, url) in samples {
                let item = EagleFileItem(path: "/fixture/\(name)", isdir: false)
                let previous = LegacyPreview(data: data, mediaURL: url)
                let expected = previous.loadfile(item: item, readsbx: sandbox)
                let reader = PreviewFixture(data: data, mediaURL: url)
                let actual = EagleFilePreviewLoader.load(
                    item: item, readsSandbox: sandbox,
                    readData: { reader.read(path: $0, maximum: $1, sandbox: sandbox) },
                    prepareMedia: { reader.prepare(item: $0, maximum: $1, sandbox: sandbox) },
                    unreadableDetails: { reader.details(path: $0) },
                    fileSize: { reader.sbxfilesize(path: $0) }
                )
                let bound = BoundPreview(data: data, mediaURL: url)
                let integrated = bound.load(item: item, readsSandbox: sandbox)
                let legacyComparable = name == "empty"
                    ? EagleLoadedFile(preview: expected.preview, text: "", editable: expected.editable)
                    : expected
                precondition(snapshot(actual) == snapshot(legacyComparable), name)
                precondition(snapshot(integrated) == snapshot(legacyComparable), name)
                let previousCalls = previous.calls.map { $0.replacingOccurrences(of: ":2097152", with: ":2097153") }
                let expectedCalls = previousCalls + (previousCalls.last?.hasSuffix(":2097153") == true && data != nil ? ["size:" + item.path] : [])
                precondition(reader.calls == expectedCalls && bound.calls == expectedCalls, name)
                if name == "photo.PNG" {
                    precondition(reader.calls == ["read:\(sandbox):\(item.path):8388608"])
                }
                if name == "movie.mp4" || name == "sound.opus" {
                    precondition(reader.calls == ["media:\(sandbox):\(item.path):134217728"])
                }
                if name == "broken.jpg" {
                    precondition(reader.calls == [
                        "read:\(sandbox):\(item.path):8388608", "read:\(sandbox):\(item.path):2097153", "size:" + item.path,
                    ])
                }
                if name == "missing.txt" {
                    let calls = ["read:\(sandbox):\(item.path):2097153"]
                    precondition(reader.calls == calls + (sandbox ? ["details:\(item.path)"] : []))
                }
                cases += 1
            }
        }
        let classifier = LegacyPreview(data: nil, mediaURL: nil)
        let extensions = ["png", "jpg", "jpeg", "gif", "heic", "heif", "bmp", "tif", "tiff", "webp",
            "mp4", "mov", "m4v", "avi", "mkv", "mp3", "m4a", "m4b", "aac", "aiff", "wav",
            "caf", "flac", "opus", "ogg", "wma", "amr", "3gp", "txt", "bin", "svg", "aif", "pdf", ""]
        for ext in extensions {
            for name in [ext, ext.uppercased()] {
                let item = EagleFileItem(path: "/fixture/\(name.isEmpty ? "file" : "file." + name)", isdir: false)
                precondition(EagleFilePreviewLoader.isImage(item) == classifier.isimage(item))
                precondition(EagleFilePreviewLoader.isMedia(item) == classifier.ismedia(item))
            }
        }
        print("PASS: \(cases) preview cases match reference, integration forwarding, exact read limits and \(extensions.count * 2) type classifications; reads and image decoding simulated")
    }
}
