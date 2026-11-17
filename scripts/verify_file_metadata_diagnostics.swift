import Foundation
import UniformTypeIdentifiers

@main struct Checks {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let fm = FileManager.default
        let directory = root.appendingPathComponent("Folder", isDirectory: true)
        let file = directory.appendingPathComponent("Café.txt")
        let missing = directory.appendingPathComponent("missing.txt")
        let symlink = root.appendingPathComponent("symlink")
        let dangling = root.appendingPathComponent("dangling")
        let contents = Data("test contents".utf8)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        try contents.write(to: file)
        try fm.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)
        try fm.createSymbolicLink(at: symlink, withDestinationURL: file)
        try fm.createSymbolicLink(at: dangling, withDestinationURL: missing)

        for item in [file, directory, missing, symlink, dangling] {
            let path = item.path
            let diagnostic = EagleFileMetadata.unreadableDetails(path: path)
            let original = ReferenceMetadata.unreadabledetails(path: path)
            precondition(diagnostic == original, "Diagnostic text changed for \(item.lastPathComponent)")
            let lines = diagnostic.split(separator: "\n")
            let exists = fm.fileExists(atPath: path)
            precondition(lines.first == "Exists: \(exists ? "yes" : "no")")
            precondition(lines.suffix(3).map(String.init) == [
                "Readable: \(fm.isReadableFile(atPath: path) ? "yes" : "no")",
                "Writable: \(fm.isWritableFile(atPath: path) ? "yes" : "no")",
                "Executable: \(fm.isExecutableFile(atPath: path) ? "yes" : "no")",
            ])
            if item == file {
                precondition(lines.contains("Kind: regular item") && lines.contains("POSIX perms: 0640"))
                precondition(lines.contains("Size: \(contents.count) bytes"))
            }
            if item == directory { precondition(lines.contains("Kind: directory")) }
            if item == symlink {
                precondition(lines.contains("Symlink: yes"))
                precondition(lines.contains("Symlink target: \(file.path)"))
            }
            if item == missing || item == dangling {
                precondition(!exists && !lines.contains { $0.hasPrefix("Kind:") })
            }
        }

        let bytesAfterRead = try Data(contentsOf: file)
        let attrsAfterRead = try fm.attributesOfItem(atPath: file.path)
        let linkAfterRead = try fm.destinationOfSymbolicLink(atPath: symlink.path)
        let danglingAfterRead = try fm.destinationOfSymbolicLink(atPath: dangling.path)
        precondition(bytesAfterRead == contents && attrsAfterRead[.posixPermissions] as? Int == 0o640)
        precondition(linkAfterRead == file.path && danglingAfterRead == missing.path)
        print("PASS: 5 diagnostics match 1057b15, including type, permission and symlink details; scratch files preserved")
    }
}
