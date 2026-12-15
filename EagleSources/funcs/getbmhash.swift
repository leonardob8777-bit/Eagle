//
//  getbmhash.swift
//  Eagle
//
//  Created by ruter on 12.05.26.
//

import Darwin
import Foundation

/// Prefer the booted manifest over the first directory returned by a
/// recursive scan. If the marker is unavailable, retain the legacy lookup.
nonisolated private func eagleActiveBootManifestHash(at prebootPath: String) -> String? {
    let activePath = (prebootPath as NSString).appendingPathComponent("active")
    let descriptor = activePath.withCString {
        Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    }
    guard descriptor >= 0 else { return nil }
    defer { Darwin.close(descriptor) }

    var status = stat()
    guard Darwin.fstat(descriptor, &status) == 0,
          status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
          status.st_nlink == 1,
          status.st_size > 0,
          status.st_size <= 256 else { return nil }

    var bytes = [UInt8](repeating: 0, count: Int(status.st_size))
    let length = bytes.count
    var offset = 0
    while offset < length {
        let count = bytes.withUnsafeMutableBytes {
            Darwin.read(descriptor, $0.baseAddress!.advanced(by: offset), length - offset)
        }
        if count < 0 && errno == EINTR { continue }
        guard count > 0 else { return nil }
        offset += count
    }
    var extra: UInt8 = 0
    guard Darwin.read(descriptor, &extra, 1) == 0,
          let raw = String(bytes: bytes, encoding: .utf8) else { return nil }
    let hash = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard hash.range(of: "^[A-Fa-f0-9]{64,128}$", options: .regularExpression) != nil else {
        return nil
    }
    return hash
}

/// The path lookup runs on the Prepare worker. Its diagnostic destination is
/// supplied by that worker rather than reaching through a MainActor global.
nonisolated func eagleBootManifestHash(in path: String, record: (String) -> Void) -> String? {
    if let active = eagleActiveBootManifestHash(at: path) {
        record("(getbmhash) active boot manifest hash found: \(active)")
        return active
    }

    let fm = FileManager.default
    let regex = try! NSRegularExpression(pattern: "^[A-Fa-f0-9]{64,128}$")

    guard let enumerator = fm.enumerator(atPath: path) else {
        record("(getbmhash) failed to enumerate path: \(path)")
        return nil
    }

    for case let file as String in enumerator {
        let name = (file as NSString).lastPathComponent
        let range = NSRange(name.startIndex..<name.endIndex, in: name)

        if regex.firstMatch(in: name, range: range) != nil {
            record("(getbmhash) matching hash found: \(name)")
            return name
        }
    }

    record("(getbmhash) no matching hash found")
    return nil
}

func getbmhash(in path: String) -> String? {
    eagleBootManifestHash(in: path, record: { globallogger.log($0) })
}

func getbmhash() -> String? {
    getbmhash(in: "/private/preboot")
}
