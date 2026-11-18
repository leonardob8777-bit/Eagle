import Darwin
import Foundation

/// Writes through the app's verified sandbox route. The caller chooses when
/// this route is available and whether a VFS fallback is permitted.
nonisolated struct EagleSandboxFileWriter: EagleSandboxFileAccess {
    func overwrite(path: String, data: Data) -> (ok: Bool, message: String) {
        let immutableMessage = clearImmutableForOverwriteIfNeeded(path: path)
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        if fd == -1 {
            let prefix = immutableMessage.map { "\($0), " } ?? ""
            return (false, "\(prefix)sbx open failed: errno=\(errno) \(String(cString: strerror(errno)))")
        }
        defer { close(fd) }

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
