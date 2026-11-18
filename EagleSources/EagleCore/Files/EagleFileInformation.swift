// File metadata representation extracted from FileInfoSheet.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

nonisolated struct EagleFileInformation {
    var id = UUID()
    var fileExists: Bool
    var kind: String
    var uttype: String
    var size: Int
    var created: String
    var modified: String
    var isSymlink: Bool
    var posixPerms: String
    var owner: String
    var group: String
    var readable: Bool
    var writable: Bool
    var executable: Bool
}
