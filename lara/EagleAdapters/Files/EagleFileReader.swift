// Bounded file reads and temporary copies extracted from FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

nonisolated enum EagleFileReader {
    static func read(
        path: String,
        readsSandbox: Bool,
        maximumSize: Int,
        outsideRead: (String, Int) -> Data?
    ) -> Data? {
        if readsSandbox {
            let url = URL(fileURLWithPath: path)
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            if #available(iOS 13.4, *) {
                return try? handle.read(upToCount: maximumSize) ?? Data()
            }
            return handle.readData(ofLength: maximumSize)
        }
        return outsideRead(path, maximumSize)
    }

    static func prepareTemporary(
        path: String,
        readsSandbox: Bool,
        maximumSize: Int64,
        temporaryDirectory: URL = URL(fileURLWithPath: NSTemporaryDirectory()),
        outsideFileSize: (String) -> Int64,
        outsideRead: (String, Int, Int64) -> Data?
    ) -> URL? {
        if readsSandbox {
            guard let size = sandboxFileSize(path: path), size > 0, size <= maximumSize else { return nil }
            return URL(fileURLWithPath: path)
        }

        let size = outsideFileSize(path)
        guard size > 0, size <= maximumSize else { return nil }

        let ext = (path as NSString).pathExtension
        let name = "santander_" + UUID().uuidString + (ext.isEmpty ? "" : ".\(ext)")
        let url = temporaryDirectory.appendingPathComponent(name)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { return nil }
        var completed = false
        defer {
            if !completed {
                try? FileManager.default.removeItem(at: url)
            }
        }

        guard let handle = try? FileHandle(forWritingTo: url) else { return nil }
        defer { try? handle.close() }

        let chunk = 1024 * 1024
        var offset: Int64 = 0
        while offset < size {
            let want = Int(min(Int64(chunk), size - offset))
            guard let data = outsideRead(path, want, offset), !data.isEmpty, data.count <= want else { return nil }
            do {
                try handle.write(contentsOf: data)
            } catch {
                return nil
            }
            offset += Int64(data.count)
        }

        completed = true
        return url
    }

    static func sandboxFileSize(path: String) -> Int64? {
        if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
           let size = attrs[.size] as? NSNumber {
            return size.int64Value
        }
        return nil
    }
}
