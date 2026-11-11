import Foundation

/// Locates the first TelephonyUI cache directory used by the passcode feature.
nonisolated enum EaglePasscodeTelephonyCache {
    static let versions = [
        "TelephonyUI-15", "TelephonyUI-14", "TelephonyUI-13", "TelephonyUI-12",
        "TelephonyUI-11", "TelephonyUI-10", "TelephonyUI-9", "TelephonyUI-8"
    ]

    static func resolve(
        directoryExists: (String) -> Bool = { path in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
        },
        record: (String) -> Void
    ) -> String? {
        for version in versions {
            let path = "/var/mobile/Library/Caches/\(version)"
            if directoryExists(path) {
                record("TelephonyUI cache: \(path)")
                return path
            }
        }
        return nil
    }
}
