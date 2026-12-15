import Foundation

typealias santanderitem = EagleFileItem

@MainActor
enum CopyFixture {
    static var copyRoot = URL(fileURLWithPath: CommandLine.arguments[1])
    static var simulatedSize: Int64 = 32
    static var failureOffset: Int64?

    static func sbxfilesize(path: String) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
    }
}

@MainActor enum EagleFileManagerAccess {
    static let live = UnusedFileAccess()
}

@MainActor struct UnusedFileAccess {
    func read(at path: String, maximumSize: Int) -> Data? {
        preconditionFailure("Temporary-copy fixtures must use chunked reads")
    }
}

@MainActor
func vfs_filesize(_ path: String) -> Int64 {
    CopyFixture.simulatedSize
}

@MainActor
func vfs_read(_ path: String, _ bytes: inout [UInt8], _ count: Int, _ offset: off_t) -> Int {
    if let failure = CopyFixture.failureOffset, offset >= failure { return 0 }
    for index in 0..<count {
        bytes[index] = UInt8((Int(offset) + index) % 251)
    }
    return count
}

// Match the current app callbacks while retaining the fixture's simulated
// VFS bytes and failure offsets.
@MainActor struct EagleAccessManager {
    static let shared = Self()

    func vfssize(path: String) -> Int64 { vfs_filesize(path) }

    func vfsreadChunk(path: String, count: Int, offset: Int64) -> Data? {
        guard count > 0, count <= 1024 * 1024,
              offset >= 0, offset <= Int64.max - Int64(count) else { return nil }
        var bytes = [UInt8](repeating: 0, count: count)
        let got = vfs_read(path, &bytes, count, off_t(offset))
        guard got > 0, got <= count else { return nil }
        return Data(bytes.prefix(got))
    }
}

@main
struct Checks {
    @MainActor
    static func main() throws {
        let fm = FileManager.default
        let root = CopyFixture.copyRoot
        func file(_ name: String) throws -> URL {
            let url = root.appendingPathComponent(name)
            try Data(name.utf8).write(to: url)
            return url
        }
        func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }

        let source = try file("source.txt")
        let resources = EagleFilePreviewResources()
        let sourceRequest = resources.begin()
        precondition(resources.accept(sourceRequest, createdFiles: []))
        resources.close()
        precondition(exists(source), "Source in the temporary directory was removed")

        let staleRequest = resources.begin()
        let currentRequest = resources.begin()
        let stale = try file("stale.txt")
        let current = try file("current.mov")
        precondition(resources.accept(currentRequest, createdFiles: [current, current]))
        precondition(!resources.accept(staleRequest, createdFiles: [stale, current]))
        precondition(!exists(stale) && exists(current))
        let savedExport = try file("updated-export.txt")
        resources.retainCreatedFile(savedExport)
        resources.close()
        resources.close()
        precondition(!exists(current) && !exists(savedExport) && exists(source))

        let pending = resources.begin()
        resources.close()
        let late = try file("late.txt")
        precondition(!resources.accept(pending, createdFiles: [late]) && !exists(late))

        let previousRequest = resources.begin()
        let previousFile = try file("previous.txt")
        precondition(resources.accept(previousRequest, createdFiles: [previousFile]))
        let nextRequest = resources.begin()
        let nextFile = try file("next.txt")
        precondition(resources.accept(nextRequest, createdFiles: [nextFile]))
        precondition(!exists(previousFile) && exists(nextFile))
        resources.close()

        let item = EagleFileItem(path: "/simulated/input.txt", isdir: false)
        func copies() throws -> Set<String> {
            Set(try fm.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("santander_") })
        }
        let before = try copies()
        CopyFixture.failureOffset = nil
        let copied = CopyFixture.prepareTemporary(item: item, readsSandbox: false, maximumSize: 2 * 1024 * 1024)!
        let copiedData = try Data(contentsOf: copied)
        precondition(copiedData == Data((0..<32).map(UInt8.init)))
        let copyRequest = resources.begin()
        precondition(resources.accept(copyRequest, createdFiles: [copied]))
        resources.close()
        let afterSuccess = try copies()
        precondition(afterSuccess == before)

        for offset: Int64 in [0, 1024 * 1024] {
            CopyFixture.simulatedSize = 1024 * 1024 + 13
            CopyFixture.failureOffset = offset
            precondition(CopyFixture.prepareTemporary(item: item, readsSandbox: false, maximumSize: 2 * 1024 * 1024) == nil)
            let afterFailure = try copies()
            precondition(afterFailure == before, "A failed copy leaked a partial file")
        }
        CopyFixture.simulatedSize = 3 * 1024 * 1024
        precondition(CopyFixture.prepareTemporary(item: item, readsSandbox: false, maximumSize: 2 * 1024 * 1024) == nil)
        let afterLimit = try copies()
        precondition(afterLimit == before)

        CopyFixture.simulatedSize = 32
        CopyFixture.failureOffset = nil
        CopyFixture.copyRoot = root.appendingPathComponent("missing-output-directory")
        precondition(CopyFixture.prepareTemporary(item: item, readsSandbox: false, maximumSize: 4096) == nil)
        CopyFixture.copyRoot = root
        let afterCreationFailure = try copies()
        precondition(afterCreationFailure == before)

        let local = EagleFileItem(path: source.path, isdir: false)
        precondition(CopyFixture.prepareTemporary(item: local, readsSandbox: true, maximumSize: 4096) == source)
        precondition(exists(source))
        print("PASS: source preservation, owned copies, stale and closed requests, repeated close and partial-read cleanup")
    }
}
