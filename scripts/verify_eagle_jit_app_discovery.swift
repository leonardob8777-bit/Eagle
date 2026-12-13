import Foundation

@main enum Checks {
    static func main() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let system = root.appendingPathComponent("Applications", isDirectory: true)
        let user = root.appendingPathComponent("User", isDirectory: true)
        try fm.createDirectory(at: system, withIntermediateDirectories: true)
        try fm.createDirectory(at: user, withIntermediateDirectories: true)

        func makeApp(_ path: URL, info: [String: Any]? = nil) throws {
            try fm.createDirectory(at: path, withIntermediateDirectories: true)
            if let info {
                let data = try PropertyListSerialization.data(
                    fromPropertyList: info, format: .xml, options: 0
                )
                try data.write(to: path.appendingPathComponent("Info.plist"))
            }
        }

        try makeApp(system.appendingPathComponent("Zeta.app"), info: [
            "CFBundleDisplayName": "Zeta", "CFBundleIdentifier": "com.example.zeta"
        ])
        try makeApp(system.appendingPathComponent("Alpha.app"), info: [
            "CFBundleName": "alpha", "CFBundleIdentifier": "com.example.alpha",
            "CFBundleIcons": ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["Old", "New"]]]
        ])
        try makeApp(system.appendingPathComponent("NoInfo.app"))
        try makeApp(system.appendingPathComponent("IgnoredFolder"))
        let container = user.appendingPathComponent("12345678-1234-1234-1234-123456789012")
        try makeApp(container.appendingPathComponent("Beta.app"), info: [
            "CFBundleDisplayName": "Beta", "CFBundleIdentifier": "com.example.beta"
        ])
        try Data("not an app directory".utf8).write(to: container.appendingPathComponent("Fake.app"))

        let entries = EagleJITAppDiscovery.scan(
            systemApplications: system.path, userApplications: user.path
        )
        precondition(entries.map(\.name) == ["alpha", "Beta", "NoInfo.app", "Zeta"])
        precondition(entries.map(\.bundle) == [
            "com.example.alpha", "com.example.beta", "unknown", "com.example.zeta"
        ])
        let alpha = entries[0]
        precondition(alpha.iconCandidatePaths == [
            alpha.path + "/New", alpha.path + "/New@2x.png", alpha.path + "/New.png"
        ])
        precondition(entries[2].iconCandidatePaths.isEmpty)
        precondition(EagleJITAppDiscovery.scan(
            systemApplications: root.appendingPathComponent("missing").path,
            userApplications: user.path
        ).map(\.name) == ["Beta"])

        let bounded = root.appendingPathComponent("Bounded", isDirectory: true)
        let huge = bounded.appendingPathComponent("Huge.app", isDirectory: true)
        let linked = bounded.appendingPathComponent("Linked.app", isDirectory: true)
        let binary = bounded.appendingPathComponent("Binary.app", isDirectory: true)
        try makeApp(huge)
        try makeApp(linked)
        try makeApp(binary)
        let oversized = try PropertyListSerialization.data(
            fromPropertyList: [
                "CFBundleDisplayName": "Should not be parsed",
                "padding": String(repeating: "x", count: 4 * 1024 * 1024)
            ], format: .binary, options: 0
        )
        precondition(oversized.count > 4 * 1024 * 1024)
        try oversized.write(to: huge.appendingPathComponent("Info.plist"))
        let external = root.appendingPathComponent("Outside.plist")
        try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleDisplayName": "External"],
            format: .xml, options: 0
        ).write(to: external)
        try fm.createSymbolicLink(
            at: linked.appendingPathComponent("Info.plist"), withDestinationURL: external
        )
        try PropertyListSerialization.data(
            fromPropertyList: [
                "CFBundleDisplayName": "Binary metadata",
                "CFBundleIdentifier": "com.example.binary"
            ], format: .binary, options: 0
        ).write(to: binary.appendingPathComponent("Info.plist"))
        let boundedEntries = EagleJITAppDiscovery.scan(
            systemApplications: bounded.path,
            userApplications: root.appendingPathComponent("missing").path
        )
        precondition(boundedEntries.map(\.name) == ["Binary metadata", "Huge.app", "Linked.app"])
        precondition(boundedEntries.map(\.bundle) == ["com.example.binary", "unknown", "unknown"])

        var generation = EagleJITDiscoveryGeneration()
        let first = generation.begin()
        precondition(generation.accepts(first, sandboxReady: true))
        let newer = generation.begin()
        precondition(!generation.accepts(first, sandboxReady: true))
        precondition(!generation.accepts(newer, sandboxReady: false))
        precondition(generation.accepts(newer, sandboxReady: true))
        print("PASS: JIT app discovery bounds plist input, preserves normal metadata and rejects stale scans")
    }
}
