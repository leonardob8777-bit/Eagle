import Foundation

nonisolated enum EaglePasscodeDigitFilename {
    static func digit(in path: String) -> String? {
        let name = (path.replacingOccurrences(of: "\\", with: "/") as NSString)
            .lastPathComponent.lowercased()
        let stem = (name as NSString).deletingPathExtension
        if stem.count == 1, "0123456789".contains(stem) { return stem }

        // TelephonyUI's "2" is a format marker, not the displayed digit.
        // Resolve this format before searching generic numeric separators.
        for value in 0...9 where name.contains("other-2-\(value)--dark") {
            return String(value)
        }
        for value in 0...9 {
            if name.contains("-\(value)-") || name.contains("-\(value)@") ||
                name.contains("_\(value)_") || name.contains("_\(value)@") {
                return String(value)
            }
        }
        return nil
    }
}
