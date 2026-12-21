import Foundation
import Darwin

/// Finds the current passcode digit files inside an already discovered cache.
nonisolated enum EaglePasscodeTargets {
    /// Alternate access and newly discovered cache generations use this
    /// stricter admission. Legacy backup selection stays unchanged. A candidate
    /// must contain complete 0–9 sets for every variant, with bounded regular
    /// PNG files that can be read without following links. The direct Passcode
    /// writer then snapshots selected originals; Styles snapshots all targets
    /// and compares their bytes again before its first write.
    static func isCompleteCandidate(
        at basePath: String,
        fileManager: FileManager = .default,
        recoverableEmpty: (String) -> Bool = { _ in false }
    ) -> Bool {
        completeCandidateTargets(at: basePath, fileManager: fileManager,
                                 recoverableEmpty: recoverableEmpty) != nil
    }

    /// The alternate provider uses the same bounded walk for its exact Apply
    /// and Restore target set. No later unbounded enumeration is needed.
    static func discoverBounded(
        at basePath: String,
        fileManager: FileManager = .default,
        recoverableEmpty: (String) -> Bool = { _ in false }
    ) -> [String: [String]]? {
        completeCandidateTargets(at: basePath, fileManager: fileManager,
                                 recoverableEmpty: recoverableEmpty)
    }

    private static func completeCandidateTargets(
        at basePath: String,
        fileManager: FileManager,
        recoverableEmpty: (String) -> Bool
    ) -> [String: [String]]? {
        var rootInfo = stat()
        guard basePath.withCString({ Darwin.lstat($0, &rootInfo) }) == 0,
              rootInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            return nil
        }
        var pending: [(path: String, relative: String, depth: Int)] = [
            (basePath, "", 0)
        ]
        var entriesSeen = 0
        var imageCount = 0
        var totalBytes: Int64 = 0
        var variants: [String: Set<String>] = [:]
        var targets: [String: [String]] = [:]
        while let directory = pending.popLast() {
            guard let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else {
                return nil
            }
            for name in names.sorted() {
                entriesSeen += 1
                guard entriesSeen <= 512, name != ".", name != ".." else { return nil }
                let path = directory.path + "/" + name
                let relative = directory.relative.isEmpty ? name : directory.relative + "/" + name
                guard relative.utf8.count <= 512 else { return nil }
                var info = stat()
                guard path.withCString({ Darwin.lstat($0, &info) }) == 0 else { return nil }
                switch info.st_mode & mode_t(S_IFMT) {
                case mode_t(S_IFDIR):
                    guard directory.depth < 6 else { return nil }
                    pending.append((path, relative, directory.depth + 1))
                case mode_t(S_IFREG):
                    guard relative.lowercased().hasSuffix(".png"),
                          let digit = EaglePasscodeDigitFilename.digit(in: relative) else { continue }
                    guard info.st_nlink == 1,
                          info.st_size >= 0,
                          info.st_size <= 8 * 1024 * 1024,
                          totalBytes <= 64 * 1024 * 1024 - info.st_size,
                          (info.st_size == 0
                           ? recoverableEmpty(path)
                           : info.st_size >= 8 && hasPNGHeader(at: path, expected: info)) else {
                        return nil
                    }
                    totalBytes += info.st_size
                    imageCount += 1
                    guard imageCount <= 160, variants.count <= 16 else { return nil }
                    targets[digit, default: []].append(path)
                    guard let variant = variantSignature(in: relative) else { continue }
                    var digits = variants[variant.signature, default: []]
                    guard digits.insert(variant.digit).inserted else { return nil }
                    variants[variant.signature] = digits
                default:
                    // A special file or link could redirect an otherwise
                    // plausible cache. Do not select that new layout.
                    return nil
                }
            }
        }
        let allDigits = Set((0...9).map(String.init))
        guard !variants.isEmpty && variants.count <= 16 &&
              variants.values.allSatisfy({ $0 == allDigits }) else { return nil }
        return targets
    }

    private static func variantSignature(in relativePath: String) -> (digit: String, signature: String)? {
        let lower = relativePath.lowercased()
        guard lower.hasSuffix(".png"),
              let digit = EaglePasscodeDigitFilename.digit(in: lower) else { return nil }
        let name = (lower as NSString).lastPathComponent
        let parent = (lower as NSString).deletingLastPathComponent
        let stem = (name as NSString).deletingPathExtension
        let normalized: String
        if stem == digit {
            normalized = "#.png"
        } else if let range = name.range(of: "other-2-\(digit)--") {
            normalized = name.replacingCharacters(in: range, with: "other-2-#--")
        } else {
            let tokens = ["-\(digit)-", "-\(digit)@", "_\(digit)_", "_\(digit)@"]
            guard let token = tokens.first(where: { name.contains($0) }),
                  let range = name.range(of: token) else { return nil }
            normalized = name.replacingCharacters(
                in: range,
                with: token.replacingOccurrences(of: digit, with: "#")
            )
        }
        return (digit, parent == "." ? normalized : parent + "/" + normalized)
    }

    private static func hasPNGHeader(at path: String, expected: stat) -> Bool {
        let fd = path.withCString { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) }
        guard fd >= 0 else { return false }
        defer { _ = Darwin.close(fd) }
        var actual = stat()
        guard Darwin.fstat(fd, &actual) == 0,
              actual.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              actual.st_dev == expected.st_dev, actual.st_ino == expected.st_ino,
              actual.st_size == expected.st_size else { return false }
        var bytes = [UInt8](repeating: 0, count: 8)
        let readCount = bytes.withUnsafeMutableBytes { buffer in
            Darwin.read(fd, buffer.baseAddress, buffer.count)
        }
        return readCount == 8 && bytes == [137, 80, 78, 71, 13, 10, 26, 10]
    }

    static func discover(
        at basePath: String,
        fileManager: FileManager = .default
    ) -> [String: [String]]? {
        guard let enumerator = fileManager.enumerator(atPath: basePath) else { return nil }
        var targets: [String: [String]] = [:]
        for case let file as String in enumerator {
            let lower = file.lowercased()
            guard lower.hasSuffix(".png") else { continue }

            if let digit = EaglePasscodeDigitFilename.digit(in: file) {
                targets[digit, default: []].append("\(basePath)/\(file)")
            }
        }
        return targets
    }
}
