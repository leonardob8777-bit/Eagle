import Darwin
import Foundation

/// App-owned, durable pre-write copies. Each mutation retains its own original
/// under the exact machine/build directory; no system preference file is moved.
nonisolated struct EagleLaunchdConfigurationBackup: Sendable {
    let root: URL
    let machine: String
    let build: String

    private var directory: URL? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789,-_")
        guard [machine, build].allSatisfy({
            !$0.isEmpty && $0.count <= 64 && $0.unicodeScalars.allSatisfy(allowed.contains)
        }) else { return nil }
        return root.appendingPathComponent("\(machine)-\(build)", isDirectory: true)
    }

    func persist(_ data: Data) -> Bool {
        guard EagleLaunchdConfigurationFileTransaction.dictionary(data) != nil,
              let directory, Self.ensureDirectory(directory) else { return false }
        let name = UUID().uuidString
        let temporary = directory.appendingPathComponent(".\(name).tmp").path
        let destination = directory.appendingPathComponent("disabled-before-\(name).plist").path
        let descriptor = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return false }
        var published = false
        defer {
            close(descriptor)
            if !published { unlink(temporary) }
        }
        let written = data.withUnsafeBytes { bytes -> Bool in
            guard let base = bytes.baseAddress else { return false }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(descriptor, base.advanced(by: offset), bytes.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return false }
                offset += count
            }
            return true
        }
        guard written, fsync(descriptor) == 0,
              rename(temporary, destination) == 0 else { return false }
        published = true
        return Self.syncDirectory(directory) && Self.readComplete(destination) == data
    }

    func state() -> EagleFileExistenceState {
        guard let directory else { return .unavailable }
        var info = stat()
        guard lstat(directory.path, &info) == 0 else {
            return errno == ENOENT ? .notFound : .unavailable
        }
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path)
        else { return .unavailable }
        let backups = names.filter { $0.hasPrefix("disabled-before-") && $0.hasSuffix(".plist") }
        if backups.isEmpty { return .notFound }
        for name in backups {
            if let data = Self.readComplete(directory.appendingPathComponent(name).path),
               EagleLaunchdConfigurationFileTransaction.dictionary(data) != nil { return .found }
        }
        return .unavailable
    }

    private static func ensureDirectory(_ url: URL) -> Bool {
        let descriptor = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if descriptor >= 0 { close(descriptor); return true }
        guard errno == ENOENT else { return false }
        let parent = url.deletingLastPathComponent()
        guard parent.path != url.path, ensureDirectory(parent) else { return false }
        guard mkdir(url.path, 0o700) == 0 || errno == EEXIST else { return false }
        return syncDirectory(url) && syncDirectory(parent)
    }

    private static func syncDirectory(_ url: URL) -> Bool {
        let descriptor = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        return fsync(descriptor) == 0
    }

    private static func readComplete(_ path: String) -> Data? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_size > 0,
              info.st_size <= EagleLaunchdConfigurationFileTransaction.maximumBytes else { return nil }
        var data = Data()
        do {
            while data.count < Int(info.st_size) {
                guard let chunk = try handle.read(upToCount: min(65536, Int(info.st_size) - data.count)),
                      !chunk.isEmpty else { return nil }
                data.append(chunk)
            }
            guard (try handle.read(upToCount: 1))?.isEmpty != false else { return nil }
            return data
        } catch { return nil }
    }
}
