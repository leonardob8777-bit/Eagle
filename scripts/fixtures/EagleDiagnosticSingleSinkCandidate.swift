// Laboratory-only file owner. It is not linked into Eagle.
// One instance owns one directory descriptor and at most one log descriptor.
import Darwin
import Foundation

nonisolated enum EagleSingleSinkStatus: Equatable, Sendable {
    case ready
    case written(UInt64)
    case inactive
    case pathChanged
    case unsafePath
    case io(Int32)
    // Some bytes reached the file. Callers must not retry as a clean failure.
    case uncertainWrite(Int, Int32)
    case writeUncertain
}

nonisolated struct EagleSingleSinkEvent: Equatable, Sendable {
    let sequence: UInt64
    let message: String
}

nonisolated final class EagleDiagnosticSingleSinkCandidate: @unchecked Sendable {
    private let lock = NSLock()
    private let directoryFD: Int32
    private let directoryPath: String
    private let directoryDevice: dev_t
    private let directoryInode: ino_t
    private let fileName: String
    private let writeChunk: @Sendable (Int32, UnsafeRawPointer, Int) -> Int
    private var fileFD: Int32 = -1
    private var pinnedDevice: dev_t?
    private var pinnedInode: ino_t?
    private var sequence: UInt64 = 0
    private var pending: [EagleSingleSinkEvent] = []
    private var uncertainWrite = false
    private static let maximumPending = 400

    init?(directory: URL, fileName: String = "eagle.log",
          writeChunk: @escaping @Sendable (Int32, UnsafeRawPointer, Int) -> Int =
              { descriptor, bytes, count in Darwin.write(descriptor, bytes, count) }) {
        guard !fileName.isEmpty, fileName != ".", fileName != "..",
              !fileName.contains("/"), !fileName.contains("\0") else { return nil }
        let descriptor = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard descriptor >= 0 else { return nil }
        var info = stat()
        guard Darwin.fstat(descriptor, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            Darwin.close(descriptor)
            return nil
        }
        self.directoryFD = descriptor
        self.directoryPath = directory.path
        self.directoryDevice = info.st_dev
        self.directoryInode = info.st_ino
        self.fileName = fileName
        self.writeChunk = writeChunk
    }

    deinit {
        if fileFD >= 0 { Darwin.close(fileFD) }
        Darwin.close(directoryFD)
    }

    private func sameIdentity(_ left: stat, _ right: stat) -> Bool {
        left.st_dev == right.st_dev && left.st_ino == right.st_ino
    }

    private func directoryIdentityMatchesLocked() -> Bool {
        var named = stat()
        var opened = stat()
        let lookup = directoryPath.withCString { Darwin.lstat($0, &named) }
        return lookup == 0 && Darwin.fstat(directoryFD, &opened) == 0 &&
            opened.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) &&
            sameIdentity(named, opened) &&
            opened.st_dev == directoryDevice && opened.st_ino == directoryInode
    }

    private func namedIdentityMatchesLocked() -> Bool {
        guard fileFD >= 0, directoryIdentityMatchesLocked() else { return false }
        var named = stat()
        var opened = stat()
        let lookup = fileName.withCString {
            Darwin.fstatat(directoryFD, $0, &named, AT_SYMLINK_NOFOLLOW)
        }
        return lookup == 0 && Darwin.fstat(fileFD, &opened) == 0 &&
            opened.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) &&
            opened.st_nlink == 1 && sameIdentity(named, opened) &&
            pinnedDevice == opened.st_dev && pinnedInode == opened.st_ino
    }

    // Startup and post-stop reopen both use this method. A previously pinned
    // inode is never silently replaced by a new occupant of the same name.
    func open() -> EagleSingleSinkStatus {
        lock.lock()
        defer { lock.unlock() }
        guard directoryIdentityMatchesLocked() else { return .pathChanged }
        if fileFD >= 0 {
            return namedIdentityMatchesLocked() ? .ready : .pathChanged
        }
        let flags = O_WRONLY | O_APPEND | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
        let descriptor = fileName.withCString { name -> Int32 in
            let existing = Darwin.openat(directoryFD, name, flags)
            if existing >= 0 { return existing }
            guard errno == ENOENT, pinnedInode == nil else { return -1 }
            let fresh = Darwin.openat(directoryFD, name,
                                      flags | O_CREAT | O_EXCL,
                                      mode_t(S_IRUSR | S_IWUSR))
            if fresh >= 0 { return fresh }
            return errno == EEXIST ? Darwin.openat(directoryFD, name, flags) : -1
        }
        guard descriptor >= 0 else {
            return [ELOOP, EISDIR, ENXIO].contains(errno) ? .unsafePath : .io(errno)
        }
        var opened = stat()
        var named = stat()
        let lookup = fileName.withCString {
            Darwin.fstatat(directoryFD, $0, &named, AT_SYMLINK_NOFOLLOW)
        }
        guard Darwin.fstat(descriptor, &opened) == 0, lookup == 0,
              opened.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              opened.st_nlink == 1, sameIdentity(opened, named) else {
            Darwin.close(descriptor)
            return .unsafePath
        }
        if let device = pinnedDevice, let inode = pinnedInode,
           device != opened.st_dev || inode != opened.st_ino {
            Darwin.close(descriptor)
            return .pathChanged
        }
        pinnedDevice = opened.st_dev
        pinnedInode = opened.st_ino
        fileFD = descriptor
        return .ready
    }

    // The attempt to write completes before this returns. Failed or partial
    // writes are never delivered to the UI queue as successful records.
    func append(_ message: String) -> EagleSingleSinkStatus {
        lock.lock()
        defer { lock.unlock() }
        guard fileFD >= 0 else { return .inactive }
        guard !uncertainWrite else { return .writeUncertain }
        guard namedIdentityMatchesLocked() else { return .pathChanged }
        guard sequence < UInt64.max else { return .io(EOVERFLOW) }
        let bytes = Array((message + "\n").utf8)
        var offset = 0
        var interruptions = 0
        while offset < bytes.count {
            let amount = bytes.withUnsafeBytes { raw in
                writeChunk(fileFD, raw.baseAddress!.advanced(by: offset),
                           bytes.count - offset)
            }
            if amount < 0 && errno == EINTR {
                interruptions += 1
                if interruptions <= 16 { continue }
                if offset == 0 { return .io(EINTR) }
                uncertainWrite = true
                return .uncertainWrite(offset, EINTR)
            }
            if amount <= 0 {
                let error = amount == 0 ? EIO : errno
                if offset == 0 { return .io(error) }
                uncertainWrite = true
                return .uncertainWrite(offset, error)
            }
            // A native write cannot report more than requested. An injected
            // transport that does so has an unknown effect and is quarantined.
            if amount > bytes.count - offset {
                uncertainWrite = true
                return .uncertainWrite(offset, EPROTO)
            }
            offset += amount
            interruptions = 0
        }
        sequence += 1
        pending.append(EagleSingleSinkEvent(sequence: sequence, message: message))
        if pending.count > Self.maximumPending {
            pending.removeFirst(pending.count - Self.maximumPending)
        }
        return .written(sequence)
    }

    func drainForPresentation() -> [EagleSingleSinkEvent] {
        lock.lock()
        defer { lock.unlock() }
        let result = pending
        pending.removeAll(keepingCapacity: true)
        return result
    }

    func clear() -> EagleSingleSinkStatus {
        lock.lock()
        defer { lock.unlock() }
        guard fileFD >= 0 else { return .inactive }
        guard namedIdentityMatchesLocked() else { return .pathChanged }
        guard Darwin.ftruncate(fileFD, 0) == 0 else { return .io(errno) }
        uncertainWrite = false
        pending.removeAll(keepingCapacity: true)
        return .ready
    }

    func stop() -> EagleSingleSinkStatus {
        lock.lock()
        defer { lock.unlock() }
        guard fileFD >= 0 else { return .inactive }
        let descriptor = fileFD
        fileFD = -1
        return Darwin.close(descriptor) == 0 ? .ready : .io(errno)
    }

    func sync() -> EagleSingleSinkStatus {
        lock.lock()
        defer { lock.unlock() }
        guard fileFD >= 0 else { return .inactive }
        guard namedIdentityMatchesLocked() else { return .pathChanged }
        return Darwin.fsync(fileFD) == 0 ? .ready : .io(errno)
    }
}
