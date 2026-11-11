import Foundation

/// Finds the current passcode digit files inside an already discovered cache.
nonisolated enum EaglePasscodeTargets {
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
