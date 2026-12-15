import Foundation

@main
struct TendiesMetadataBoundsFixture {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else { fatalError("Missing fixture paths") }
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let fm = FileManager.default
        let archive = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
        do {
            _ = try EagleTendiesPackage.withDescriptors(
                data: archive, maximumDescriptorsPerInstall: 1, log: { _ in }
            ) { _ -> Bool in true }
            fatalError("Oversized ZIP metadata was accepted")
        } catch EagleTendiesPackageError.packageTooLarge {
            print("PASS: oversized declared ZIP metadata rejected before extraction")
        }

        let small = root.appendingPathComponent("small", isDirectory: true)
        try fm.createDirectory(at: small, withIntermediateDirectories: true)
        let smallPlist = small.appendingPathComponent("Wallpaper.plist")
        try PropertyListSerialization.data(
            fromPropertyList: ["identifier": 1], format: .binary, options: 0
        ).write(to: smallPlist)
        try EagleTendiesPackage.randomize(descriptor: small, log: { _ in })
        let updated = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: smallPlist), options: [], format: nil
        ) as! [String: Any]
        precondition((updated["identifier"] as? Int ?? 0) >= 10_000,
                     "Small valid metadata was rejected")
        print("PASS: small metadata still receives a fresh identifier")

        let oversized = root.appendingPathComponent("oversized", isDirectory: true)
        try fm.createDirectory(at: oversized, withIntermediateDirectories: true)
        let oversizedPlist = oversized.appendingPathComponent("Wallpaper.plist")
        _ = fm.createFile(atPath: oversizedPlist.path, contents: Data())
        let handle = try FileHandle(forWritingTo: oversizedPlist)
        try handle.truncate(atOffset: UInt64(32 * 1024 * 1024 + 1))
        try handle.close()
        do {
            try EagleTendiesPackage.randomize(descriptor: oversized, log: { _ in })
            fatalError("Oversized metadata was accepted")
        } catch EagleTendiesPackageError.packageTooLarge {
            precondition(!fm.fileExists(atPath: oversized.appendingPathComponent(
                "com.apple.posterkit.provider.descriptor.identifier").path),
                "Oversized metadata caused a partial descriptor write")
            print("PASS: oversized metadata rejected before allocation and publication")
        }

        let aggregate = root.appendingPathComponent("aggregate", isDirectory: true)
        try fm.createDirectory(at: aggregate, withIntermediateDirectories: true)
        let payload = Data(repeating: 0x41, count: 28 * 1024 * 1024)
        let original = try PropertyListSerialization.data(
            fromPropertyList: ["identifier": 1, "blob": payload],
            format: .binary, options: 0
        )
        precondition(original.count < 32 * 1024 * 1024,
                     "Aggregate fixture exceeded the single-file bound")
        for index in 0..<5 {
            let child = aggregate.appendingPathComponent(String(index), isDirectory: true)
            try fm.createDirectory(at: child, withIntermediateDirectories: true)
            try original.write(to: child.appendingPathComponent("Wallpaper.plist"))
        }
        do {
            try EagleTendiesPackage.randomize(descriptor: aggregate, log: { _ in })
            fatalError("Aggregate metadata exceeded its limit without rejection")
        } catch EagleTendiesPackageError.packageTooLarge {
            let first = aggregate.appendingPathComponent("0/Wallpaper.plist")
            let after = try Data(contentsOf: first)
            precondition(after == original,
                         "Aggregate limit left a partial metadata rewrite")
            print("PASS: aggregate metadata rejected before any rewrite")
        }
    }
}
