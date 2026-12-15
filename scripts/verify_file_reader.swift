import Foundation

typealias santanderitem = EagleFileItem

@MainActor enum ReadFixture {
    static var root = URL(fileURLWithPath: CommandLine.arguments[1])
    static var size: Int64 = 32
    static var failureOffset: Int64?
    static var shortRead: Int?
    static var invalidCount = false
    static var calls: [String] = []
    static let data = Data("Hello, Eagle 👋\nsecond line".utf8)

    static func outsideRead(path: String, maximum: Int) -> Data? {
        calls.append("data:\(path):\(maximum)")
        return path.hasSuffix("missing") ? nil : Data(data.prefix(maximum))
    }

    static func copies() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("santander_") })
    }
}

@MainActor enum EagleFileManagerAccess {
    static let live = FixtureAccess()
}

@MainActor struct FixtureAccess {
    func read(at path: String, maximumSize: Int) -> Data? {
        ReadFixture.outsideRead(path: path, maximum: maximumSize)
    }
}

@MainActor func vfs_filesize(_ path: String) -> Int64 {
    ReadFixture.calls.append("size:\(path)")
    return ReadFixture.size
}

@MainActor func vfs_read(_ path: String, _ bytes: inout [UInt8], _ count: Int, _ offset: off_t) -> Int {
    ReadFixture.calls.append("chunk:\(path):\(count):\(offset)")
    if ReadFixture.invalidCount { return count + 1 }
    if let failure = ReadFixture.failureOffset, offset >= failure { return 0 }
    let got = min(count, ReadFixture.shortRead ?? count)
    for index in 0..<got {
        bytes[index] = UInt8((Int(offset) + index) % 251)
    }
    return got
}

// The extracted app callbacks call the selected manager. Keep that call in
// the fixture and route its simulated VFS methods through the existing probe.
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

@MainActor enum ReferenceReader {}
@MainActor enum CurrentReader {}

@main struct Checks {
    @MainActor static func main() throws {
        let fm = FileManager.default
        let root = ReadFixture.root
        let item = EagleFileItem(path: "/simulated/input.txt", isdir: false)
        if CommandLine.arguments.last == "--write-failure" {
            let before = try ReadFixture.copies()
            precondition(CurrentReader.prepareTemporary(item: item, readsSandbox: false, maximumSize: 4096) == nil)
            let after = try ReadFixture.copies()
            precondition(before == after, "Write failure leaked a partial copy")
            precondition(ReadFixture.calls == ["size:\(item.path)", "chunk:\(item.path):32:0"])
            print("PASS: throwing FileHandle write failure returns nil and removes the partial copy; file-size limit confined to this child")
            return
        }

        var readCases = 0
        for (name, data) in [("empty", Data()), ("unicode.txt", ReadFixture.data), ("binary.bin", Data([0, 1, 2, 255]))] {
            let url = root.appendingPathComponent(name)
            try data.write(to: url)
            for limit in [0, 1, 8, 1024] {
                ReadFixture.calls = []
                let expected = ReferenceReader.readdata(path: url.path, readsbx: true, max: limit)
                let actual = CurrentReader.read(path: url.path, readsSandbox: true, maximumSize: limit)
                precondition(actual == expected && actual == Data(data.prefix(limit)))
                precondition(ReadFixture.calls.isEmpty)
                readCases += 1
            }
            let local = EagleFileItem(path: url.path, isdir: false)
            for limit: Int64 in [0, 1, 4096] {
                let expected = ReferenceReader.preparetemp(item: local, readsbx: true, maxbytes: limit)
                let actual = CurrentReader.prepareTemporary(item: local, readsSandbox: true, maximumSize: limit)
                precondition(actual == expected)
                precondition(actual == (data.isEmpty || Int64(data.count) > limit ? nil : url))
                let unchanged = try Data(contentsOf: url)
                precondition(unchanged == data)
                precondition(ReadFixture.calls.isEmpty)
            }
        }
        for sandbox in [true, false] {
            for path in [root.appendingPathComponent("missing").path, root.appendingPathComponent("unicode.txt").path] {
                for limit in [0, 1, 4096] {
                    ReadFixture.calls = []
                    let expected = ReferenceReader.readdata(path: path, readsbx: sandbox, max: limit)
                    let calls = ReadFixture.calls
                    ReadFixture.calls = []
                    let actual = CurrentReader.read(path: path, readsSandbox: sandbox, maximumSize: limit)
                    precondition(actual == expected && ReadFixture.calls == calls)
                    readCases += 1
                }
            }
        }

        let baseline = try ReadFixture.copies()
        let scenarios: [(Int64, Int64?, Int?)] = [
            (-1, nil, nil), (0, nil, nil), (32, nil, nil),
            (1024 * 1024 + 13, nil, nil), (1024 * 1024 + 13, nil, 65536),
            (32, 0, nil), (1024 * 1024 + 13, 1024 * 1024, nil),
            (3 * 1024 * 1024, nil, nil),
        ]
        for (size, failure, shortRead) in scenarios {
            ReadFixture.size = size
            ReadFixture.failureOffset = failure
            ReadFixture.shortRead = shortRead
            ReadFixture.calls = []
            let expected = ReferenceReader.preparetemp(item: item, readsbx: false, maxbytes: 2 * 1024 * 1024)
            let calls = ReadFixture.calls
            ReadFixture.calls = []
            let actual = CurrentReader.prepareTemporary(item: item, readsSandbox: false, maximumSize: 2 * 1024 * 1024)
            precondition((expected == nil) == (actual == nil) && ReadFixture.calls == calls)
            if let expected, let actual {
                let oldData = try Data(contentsOf: expected)
                let newData = try Data(contentsOf: actual)
                precondition(oldData == newData && newData.count == size)
                try fm.removeItem(at: expected)
                try fm.removeItem(at: actual)
            }
            let after = try ReadFixture.copies()
            precondition(after == baseline, "Failed read left a partial file")
        }

        ReadFixture.size = 32
        ReadFixture.failureOffset = nil
        ReadFixture.shortRead = nil
        ReadFixture.invalidCount = true
        precondition(CurrentReader.prepareTemporary(item: item, readsSandbox: false, maximumSize: 4096) == nil)
        ReadFixture.invalidCount = false
        for chunk in [Data(), Data(repeating: 1, count: 33)] {
            precondition(EagleFileReader.prepareTemporary(
                path: item.path, readsSandbox: false, maximumSize: 4096, temporaryDirectory: root,
                outsideFileSize: { _ in 32 }, outsideRead: { _, _, _ in chunk }
            ) == nil)
        }
        let afterInvalid = try ReadFixture.copies()
        precondition(afterInvalid == baseline)
        ReadFixture.root = root.appendingPathComponent("missing-directory")
        precondition(CurrentReader.prepareTemporary(item: item, readsSandbox: false, maximumSize: 4096) == nil)
        ReadFixture.root = root
        let afterCreation = try ReadFixture.copies()
        precondition(afterCreation == baseline)
        print("PASS: \(readCases) reads, 9 original-path checks and \(scenarios.count) copy scenarios match reference; bounds, short reads, invalid chunks and failed-copy cleanup; native reads simulated")
    }
}
