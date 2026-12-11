import Darwin
import Foundation

/// Existing direct write with VFS fallback, isolated from Whitelist presentation.
@MainActor
enum EagleWhitelistWriter {
    static func write(path: String, data: Data, access: EagleWhitelistAccess) -> String {
        guard !knownUnsafeExistingTarget(path: path) else {
            return "unsafe target: not a single regular file"
        }
        let fd = open(path, O_WRONLY | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o644)
        if fd == -1 {
            if errno == ELOOP || errno == EISDIR || errno == ENXIO {
                return "unsafe target: open rejected a link or special file"
            }
            return vfsFallback(path: path, data: data, reason: "open failed: errno=\(errno) \(String(cString: strerror(errno)))", access: access)
        }
        defer { close(fd) }

        var info = stat()
        guard fstat(fd, &info) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              info.st_nlink == 1 else {
            return "unsafe target: not a single regular file"
        }
        if ftruncate(fd, 0) != 0 {
            return vfsFallback(path: path, data: data, reason: "truncate failed: errno=\(errno) \(String(cString: strerror(errno)))", access: access)
        }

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

    // Protected system paths may be invisible to lstat. Direct opens are
    // checked again by descriptor; the existing VFS fallback stays separate.
    private static func knownUnsafeExistingTarget(path: String) -> Bool {
        var info = stat()
        guard path.withCString({ Darwin.lstat($0, &info) }) == 0 else { return false }
        return (info.st_mode & mode_t(S_IFMT)) != mode_t(S_IFREG) || info.st_nlink != 1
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
