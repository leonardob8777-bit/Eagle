import Darwin
import Foundation

/// Read-only document handling for the existing MobileIdentityData screen.
nonisolated enum EagleWhitelistDocument {
    struct Target: Identifiable {
        let id = UUID()
        let name: String
        let path: String
    }

    static func targets() -> [Target] {
        [
            .init(name: "Rejections.plist", path: "/private/var/db/MobileIdentityData/Rejections.plist"),
            .init(name: "AuthListBannedUpps.plist", path: "/private/var/db/MobileIdentityData/AuthListBannedUpps.plist"),
            .init(name: "AuthListBannedCdHashes.plist", path: "/private/var/db/MobileIdentityData/AuthListBannedCdHashes.plist"),
        ]
    }

    static func read(path: String, maxSize: Int) -> Data? {
        guard !path.isEmpty, maxSize >= 0 else { return nil }
        let descriptor = path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard Darwin.fstat(descriptor, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_size >= 0 else { return nil }
        let expected = min(maxSize, Int(info.st_size))
        var data = Data()
        data.reserveCapacity(expected)
        do {
            while data.count < expected {
                let chunk = try handle.read(upToCount: min(64 * 1024, expected - data.count))
                guard let chunk, !chunk.isEmpty else { return nil }
                data.append(chunk)
            }
            if info.st_size <= maxSize {
                let extra = try handle.read(upToCount: 1)
                guard extra == nil || extra?.isEmpty == true else { return nil }
            }
            return data
        } catch {
            return nil
        }
    }

    static func render(data: Data) -> String {
        if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let xmlData = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0),
           let xml = String(data: xmlData, encoding: .utf8) {
            return xml
        }

        if let s = String(data: data, encoding: .utf8) {
            return s
        }

        let maxBytes = min(data.count, 4096)
        let hex = data.prefix(maxBytes).map { String(format: "%02x", $0) }.joined(separator: " ")
        if data.count > maxBytes {
            return hex + "\n... (\(data.count) bytes total)"
        }
        return hex
    }
}
