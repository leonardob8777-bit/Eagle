//
//  fetchkcache.swift
//  Eagle
//
//  Created by ruter on 12.05.26.
//

import Darwin
import Foundation

func syskcpath() -> String? {
    guard let hash = getbmhash() else { return nil }
    return "/private/preboot/\(hash)/System/Library/Caches/com.apple.kernelcaches/kernelcache"
}

func eagleKernelCachePath() -> String? {
    guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
    return docs.appendingPathComponent("kernelcache").path
}

/// Publish only a completed capture. The staging file lives beside the
/// existing cache so rename never needs a cross-volume copy or truncation.
nonisolated enum EagleKernelCachePublication {
    static func backupPath(for destinationPath: String) -> String {
        destinationPath + ".eagle-previous"
    }

    /// Keep the old bytes recoverable while removing them from the active
    /// pathname. Native offset initialization can open that pathname before
    /// checking the saved device/build identity.
    static func parkExisting(at destinationPath: String) -> Bool {
        guard !destinationPath.isEmpty else { return false }
        var current = stat()
        let found = destinationPath.withCString { Darwin.lstat($0, &current) }
        if found != 0 { return errno == ENOENT }
        let currentType = current.st_mode & mode_t(S_IFMT)
        guard currentType == mode_t(S_IFREG) || currentType == mode_t(S_IFLNK) else { return false }

        let backup = backupPath(for: destinationPath)
        var previous = stat()
        let backupFound = backup.withCString { Darwin.lstat($0, &previous) }
        if backupFound == 0 { return false }
        guard errno == ENOENT else { return false }
        return destinationPath.withCString { from in
            backup.withCString { to in
                Darwin.renameatx_np(AT_FDCWD, from, AT_FDCWD, to, UInt32(RENAME_EXCL)) == 0
            }
        }
    }

    static func discardBackup(for destinationPath: String) -> Bool {
        let backup = backupPath(for: destinationPath)
        return backup.withCString { Darwin.unlink($0) == 0 || errno == ENOENT }
    }

    /// The Laboratory reset removes both exact app-owned names. Unlinking a
    /// final symlink removes the link itself, never the file it points to.
    static func removeStoredCaches(at destinationPath: String) -> Bool {
        guard !destinationPath.isEmpty else { return false }
        var succeeded = true
        for path in [destinationPath, backupPath(for: destinationPath)] {
            var info = stat()
            let found = path.withCString { Darwin.lstat($0, &info) }
            if found != 0 {
                if errno != ENOENT { succeeded = false }
                continue
            }
            let type = info.st_mode & mode_t(S_IFMT)
            guard type == mode_t(S_IFREG) || type == mode_t(S_IFLNK) else {
                succeeded = false
                continue
            }
            if path.withCString({ Darwin.unlink($0) }) != 0 { succeeded = false }
        }
        return succeeded
    }

    static func publish(
        to destinationPath: String,
        writeStaged: (Int32) -> Int?
    ) -> Bool {
        guard !destinationPath.isEmpty else { return false }
        let stagingPath = destinationPath + ".eagle-staging-" + UUID().uuidString
        let descriptor = stagingPath.withCString {
            Darwin.open($0, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        }
        guard descriptor >= 0 else { return false }
        defer {
            Darwin.close(descriptor)
            _ = stagingPath.withCString { Darwin.unlink($0) }
        }

        guard let bytesWritten = writeStaged(descriptor), bytesWritten >= 6 else { return false }
        var status = stat()
        guard Darwin.fstat(descriptor, &status) == 0,
              status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              status.st_nlink == 1,
              status.st_size == Int64(bytesWritten),
              Darwin.fsync(descriptor) == 0 else { return false }
        var magic = [UInt8](repeating: 0, count: 2)
        let magicCount = magic.withUnsafeMutableBytes {
            Darwin.pread(descriptor, $0.baseAddress, 2, 0)
        }
        guard magicCount == 2, magic[0] == 0x30, magic[1] == 0x84 else { return false }
        return stagingPath.withCString { from in
            destinationPath.withCString { to in
                Darwin.renameatx_np(AT_FDCWD, from, AT_FDCWD, to, UInt32(RENAME_EXCL)) == 0
            }
        }
    }
}

func fetchkcache() -> Bool {
    guard ds_is_ready(),
          ds_get_our_proc() != 0,
          ds_get_our_task() != 0,
          off_proc_p_fd != 0,
          off_filedesc_fd_ofiles != 0,
          off_fileproc_fp_glob != 0,
          off_fileglob_fg_data != 0,
          off_vnode_v_data != 0,
          off_namecache_nc_vp != 0,
          off_namecache_nc_child_tqe_next != 0 else {
        globallogger.log("(fetchkcache) exploit, self proc/task, or offsets not ready")
        return false
    }

    guard let kcpath = syskcpath() else {
        globallogger.log("(fetchkcache) failed to get kernelcache path")
        return false
    }

    guard let outpath = eagleKernelCachePath() else {
        globallogger.log("(fetchkcache) failed to get output path")
        return false
    }

    let fakeread = "/private/preboot/Cryptexes/OS/System/Library/CoreServices/RestoreVersion.plist"

    guard EagleKernelCachePublication.parkExisting(at: outpath) else {
        globallogger.log("(fetchkcache) could not park the previous kernelcache")
        return false
    }

    var ogvn: UInt64 = 0
    var ogvd: UInt64 = 0

    let redirect = kcpath.withCString { kcCString in
        vn_fileredirect(fakeread, kcCString, &ogvn, &ogvd)
    }
    if !redirect {
        globallogger.log("(fetchkcache) failed to redirect vnode")
        return false
    }
    defer { vn_fileunredirect(ogvn, ogvd) }

    let src = open(fakeread, O_RDONLY)
    if src < 0 {
        globallogger.log("(fetchkcache) failed to open redirected source")
        return false
    }
    defer { close(src) }

    let published = EagleKernelCachePublication.publish(to: outpath) { dst -> Int? in
        var buffer = [UInt8](repeating: 0, count: 0x4000)
        let bufferSize = buffer.count
        var totalBytes = 0
        while true {
            let n = buffer.withUnsafeMutableBytes { rawBuffer in
                Darwin.read(src, rawBuffer.baseAddress!, bufferSize)
            }
            if n < 0 {
                if errno == EINTR { continue }
                globallogger.log("(fetchkcache) failed to read kernelcache")
                return nil
            }
            if n == 0 { return totalBytes }

            var written = 0
            while written < n {
                let w = buffer.withUnsafeBytes { rawBuffer in
                    Darwin.write(dst, rawBuffer.baseAddress!.advanced(by: written), n - written)
                }
                if w < 0 && errno == EINTR { continue }
                if w <= 0 {
                    globallogger.log("(fetchkcache) failed to write kernelcache")
                    return nil
                }
                written += w
            }
            guard totalBytes <= Int.max - n else { return nil }
            totalBytes += n
        }
    }
    guard published else {
        globallogger.log("(fetchkcache) kernelcache capture was not published")
        return false
    }
    if !EagleKernelCachePublication.discardBackup(for: outpath) {
        globallogger.log("(fetchkcache) new cache is active; previous backup cleanup failed")
    }

    globallogger.log("(fetchkcache) kernelcache fetch success!")
    return true
}
