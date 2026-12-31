import Foundation

nonisolated enum EaglePasscodeDigitFilename {
    static func digit(in path: String) -> String? {
        let name = (path.replacingOccurrences(of: "\\", with: "/") as NSString)
            .lastPathComponent.lowercased()
        let stem = (name as NSString).deletingPathExtension
        if stem.count == 1, "0123456789".contains(stem) { return stem }

        // TelephonyUI's "2" is a format marker, not the displayed digit.
        // Resolve this format before searching generic numeric separators.
        for value in 0...9 where name.contains("other-2-\(value)--") {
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

    /// Recognize only the complete current English white layout observed by
    /// the file-based cache route. These paths are comparison keys, never new
    /// write targets. Another locale, white-bold, mixed or incomplete layout
    /// does not authorize ignoring a missing saved variant.
    static func retiredMaskBoldPaths(currentTargets: [String]) -> Set<String> {
        guard currentTargets.count == 10, Set(currentTargets).count == 10,
              let first = currentTargets.first else { return [] }
        let parent = (first as NSString).deletingLastPathComponent
        let legends = ["", "", "A B C", "D E F", "G H I", "J K L",
                       "M N O", "P Q R S", "T U V", "W X Y Z"]
        let expected = Set((0...9).map { digit in
            parent + "/en-\(digit)-\(legends[digit])--white.png"
        })
        guard Set(currentTargets) == expected else { return [] }
        return Set(currentTargets.map { path in
            String(path.dropLast("--white.png".count)) + "--mask-bold.png"
        })
    }
}
