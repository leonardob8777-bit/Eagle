import Darwin
import Foundation

/// Writes through the app's verified sandbox route. The caller chooses when
/// this route is available and whether a VFS fallback is permitted.
nonisolated struct EagleSandboxFileWriter: EagleSandboxFileAccess {
    static func isUnsafeTargetFailure(_ result: (ok: Bool, message: String)) -> Bool {
        !result.ok && result.message.hasPrefix("unsafe target:")
    }

    func overwrite(path: String, data: Data) -> (ok: Bool, message: String) {
        guard !Self.knownUnsafeTarget(path: path) else {
            return (false, "unsafe target: not a single regular file")
        }
        // iOS 16 still needs its original immutable-flag handling. The
        // lstat above prevents a visible link from reaching that path call.
        let immutableMessage = clearImmutableForOverwriteIfNeeded(path: path)
        let flags = O_WRONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
        let fd = path.withCString { target in
            let existing = Darwin.open(target, flags)
            if existing >= 0 { return existing }
            guard errno == ENOENT else { return -1 }
            let created = Darwin.open(target, flags | O_CREAT | O_EXCL, 0o644)
            if created >= 0 { return created }
            return errno == EEXIST ? Darwin.open(target, flags) : -1
        }
        if fd == -1 {
            if errno == ELOOP || errno == EISDIR || errno == ENXIO {
                return (false, "unsafe target: open rejected a link or special file")
            }
            let prefix = immutableMessage.map { "\($0), " } ?? ""
            return (false, "\(prefix)sbx open failed: errno=\(errno) \(String(cString: strerror(errno)))")
        }
        defer { close(fd) }

        var info = stat()
        guard fstat(fd, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_nlink == 1 else {
            return (false, "unsafe target: not a single regular file")
        }
        if ftruncate(fd, 0) != 0 {
            return (false, "sbx truncate failed: errno=\(errno) \(String(cString: strerror(errno)))")
        }

        var total = 0
        let wroteAll = data.withUnsafeBytes { pointer -> Bool in
            guard let base = pointer.baseAddress else { return pointer.count == 0 }
            while total < pointer.count {
                let count = write(fd, base.advanced(by: total), pointer.count - total)
                if count <= 0 { return false }
                total += count
            }
            return true
        }

        if !wroteAll {
            return (false, "sbx write failed: errno=\(errno) \(String(cString: strerror(errno)))")
        }
        if ftruncate(fd, off_t(total)) != 0 {
            return (false, "sbx truncate failed: errno=\(errno) \(String(cString: strerror(errno)))")
        }
        return (true, "ok (\(total) bytes)")
    }

    /// A protected path may not be inspectable locally. Only an observed
    /// link, hardlink or special file is rejected before any write route.
    static func knownUnsafeTarget(path: String) -> Bool {
        var info = stat()
        guard path.withCString({ Darwin.lstat($0, &info) }) == 0 else { return false }
        return (info.st_mode & mode_t(S_IFMT)) != mode_t(S_IFREG) || info.st_nlink != 1
    }

    private func clearImmutableForOverwriteIfNeeded(path: String) -> String? {
        let majorVersion = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        guard majorVersion == 16 else { return nil }

        let manager = FileManager.default
        guard let attributes = try? manager.attributesOfItem(atPath: path) else { return nil }

        var updates: [FileAttributeKey: Any] = [:]
        if (attributes[.immutable] as? NSNumber)?.boolValue == true {
            updates[.immutable] = false
        }
        if (attributes[.appendOnly] as? NSNumber)?.boolValue == true {
            updates[.appendOnly] = false
        }
        guard !updates.isEmpty else { return nil }

        do {
            try manager.setAttributes(updates, ofItemAtPath: path)
            return nil
        } catch {
            return "clear immutable failed: \(error.localizedDescription)"
        }
    }
}
