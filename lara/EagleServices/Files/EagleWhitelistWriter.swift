import Darwin
import Foundation

/// Existing direct write with VFS fallback, isolated from Whitelist presentation.
@MainActor
enum EagleWhitelistWriter {
    static func write(path: String, data: Data, access: EagleWhitelistAccess) -> String {
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        if fd == -1 {
            return vfsFallback(path: path, data: data, reason: "open failed: errno=\(errno) \(String(cString: strerror(errno)))", access: access)
        }
        defer { close(fd) }

        var total = 0
        let wroteAll = data.withUnsafeBytes { ptr -> Bool in
            guard let base = ptr.baseAddress else { return data.isEmpty }
            while total < ptr.count {
                let n = Darwin.write(fd, base.advanced(by: total), ptr.count - total)
                if n <= 0 { return false }
                total += n
            }
            return true
        }

        if !wroteAll {
            return vfsFallback(path: path, data: data, reason: "write failed: errno=\(errno) \(String(cString: strerror(errno)))", access: access)
        }

        return "ok (\(total) bytes)"
    }

    private static func vfsFallback(path: String, data: Data, reason: String, access: EagleWhitelistAccess) -> String {
        guard access.isVFSReady else {
            return reason + " | vfs not ready"
        }
        let ok = access.overwriteWithVFS(path: path, data: data)
        return ok ? "ok (vfs overwrite)" : reason + " | vfs overwrite failed"
    }
}

/// Applies one empty XML plist to each target in the supplied order.
@MainActor
enum EagleWhitelistPatch {
    enum Result {
        case failedToBuildPlist
        case completed(failures: [String])
    }

    static func apply(
        targets: [EagleWhitelistDocument.Target],
        makeData: () -> Data? = {
            try? PropertyListSerialization.data(fromPropertyList: [:], format: .xml, options: 0)
        },
        write: (_ path: String, _ data: Data) -> String
    ) -> Result {
        guard let data = makeData() else { return .failedToBuildPlist }
        var failures: [String] = []
        for target in targets {
            let result = write(target.path, data)
            if !result.hasPrefix("ok") {
                failures.append("\(target.name): \(result)")
            }
        }
        return .completed(failures: failures)
    }
}
