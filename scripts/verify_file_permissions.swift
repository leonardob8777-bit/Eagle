import Darwin
import Foundation

nonisolated enum Operation: Equatable {
    case mode(String, UInt16)
    case owner(String, UInt32, UInt32)
    case write(String, Data)
    case readback(String)
}

@MainActor enum Fixture {
    static var operations: [Operation] = []
    static var modeResult: Int32 = 0
    static var ownerResults: [Int32] = []
    static var writeResult = true
    static var writeDifferentBytes = false
    static var selectedPath: String?
    static var leaseAllowed = true
    static var nativeReady = true
    static var leaseBegins = 0
    static var leaseEnds = 0
    static var activeLeases = 0
    static let wrongBytes = Data("different bytes from the simulated writer".utf8)

    static func reset() {
        operations = []
        modeResult = 0
        ownerResults = []
        writeResult = true
        writeDifferentBytes = false
        selectedPath = nil
        leaseAllowed = true
        nativeReady = true
        leaseBegins = 0
        leaseEnds = 0
        activeLeases = 0
    }
}

nonisolated func eagle_rc_lease_begin_operation() -> Bool {
    MainActor.assumeIsolated {
        Fixture.leaseBegins += 1
        guard Fixture.leaseAllowed else { return false }
        Fixture.activeLeases += 1
        return true
    }
}

nonisolated func eagle_rc_lease_end_operation() {
    MainActor.assumeIsolated {
        precondition(Fixture.activeLeases > 0)
        Fixture.activeLeases -= 1
        Fixture.leaseEnds += 1
    }
}

nonisolated func ds_is_ready() -> Bool {
    MainActor.assumeIsolated { Fixture.nativeReady }
}

// These are controlled test functions, not the device's native operations.
// Every caller in this fixture runs on its @MainActor entry point.
nonisolated func apfs_mod(_ path: UnsafePointer<CChar>, _ mode: mode_t) -> Int32 {
    let value = String(cString: path)
    return MainActor.assumeIsolated {
        precondition(Fixture.activeLeases > 0, "Mode mutation ran without a native lease")
        Fixture.operations.append(.mode(value, UInt16(mode)))
        return Fixture.modeResult
    }
}

nonisolated func apfs_own(_ path: UnsafePointer<CChar>, _ uid: uid_t, _ gid: gid_t) -> Int32 {
    let value = String(cString: path)
    return MainActor.assumeIsolated {
        precondition(Fixture.activeLeases > 0, "Ownership mutation ran without a native lease")
        Fixture.operations.append(.owner(value, UInt32(uid), UInt32(gid)))
        return Fixture.ownerResults.isEmpty ? 0 : Fixture.ownerResults.removeFirst()
    }
}

nonisolated protocol FixturePrepareEngine: Sendable {
    var filePermissions: (any EagleFilePermissionsAccess)? { get }
}

nonisolated struct FixtureEngine: FixturePrepareEngine {
    let filePermissions: (any EagleFilePermissionsAccess)?
}

nonisolated struct FixtureAlternativePermissions: EagleFilePermissionsAccess {
    func isReadyForPermission() -> Bool { true }
    func changeMode(path: String, mode: UInt16) -> Bool {
        MainActor.assumeIsolated { Fixture.operations.append(.mode(path, mode)) }
        return true
    }
    func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool {
        MainActor.assumeIsolated { Fixture.operations.append(.owner(path, uid, gid)) }
        return true
    }
}

@MainActor final class EagleAccessManager {
    static let shared = EagleAccessManager()
    var dsready = true
    var prepareEngine: any FixturePrepareEngine = FixtureEngine(
        filePermissions: EagleDarkSwordFilePermissions()
    )

    /* ACTUAL_FILE_PERMISSION_ACCESS */

    func overwriteFile(target: String, data: Data) -> (ok: Bool, message: String) {
        precondition(target == Fixture.selectedPath, "A test write escaped the selected scratch file")
        Fixture.operations.append(.write(target, data))
        guard Fixture.writeResult else { return (false, "Simulated overwrite failure") }
        do {
            try (Fixture.writeDifferentBytes ? Fixture.wrongBytes : data)
                .write(to: URL(fileURLWithPath: target), options: .atomic)
        } catch {
            preconditionFailure("Scratch fixture write failed: \(error)")
        }
        return (true, "ok")
    }
}

@MainActor enum FixtureReadback {
    static func data(contentsOf url: URL) throws -> Data {
        precondition(url.path == Fixture.selectedPath, "Readback escaped the selected scratch file")
        Fixture.operations.append(.readback(url.path))
        return try Data(contentsOf: url)
    }
}

@MainActor enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
}

@MainActor struct EagleThemedApp {
    let bundleIdentifier: String
}

@main struct Checks {
    @MainActor static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let fm = FileManager.default
        let nativePath = "/simulated/Álbum 🦅/icon file.png"
        let access: any EagleFilePermissionsAccess = EagleDarkSwordFilePermissions()
        var modeCases = 0
        for mode: UInt16 in [0, 0o755, UInt16.max] {
            for result: Int32 in [0, -1, 7] {
                Fixture.reset()
                Fixture.modeResult = result
                precondition(access.changeMode(path: nativePath, mode: mode) == (result == 0))
                precondition(Fixture.operations == [.mode(nativePath, mode)])
                precondition(Fixture.leaseBegins == 1 && Fixture.leaseEnds == 1 && Fixture.activeLeases == 0)
                modeCases += 1
            }
        }
        var ownerCases = 0
        for (uid, gid): (UInt32, UInt32) in [
            (0, 0), (501, 501), (33, 33), (UInt32.max, UInt32.max), (1, UInt32.max),
        ] {
            for result: Int32 in [0, -1, 7] {
                Fixture.reset()
                Fixture.ownerResults = [result]
                precondition(access.changeOwner(path: nativePath, uid: uid, gid: gid) == (result == 0))
                precondition(Fixture.operations == [.owner(nativePath, uid, gid)])
                precondition(Fixture.ownerResults.isEmpty)
                precondition(Fixture.leaseBegins == 1 && Fixture.leaseEnds == 1 && Fixture.activeLeases == 0)
                ownerCases += 1
            }
        }

        Fixture.reset()
        Fixture.leaseAllowed = false
        precondition(!access.changeMode(path: nativePath, mode: 0o755))
        precondition(!access.changeOwner(path: nativePath, uid: 501, gid: 501))
        precondition(Fixture.operations.isEmpty && Fixture.leaseBegins == 2 &&
                     Fixture.leaseEnds == 0 && Fixture.activeLeases == 0,
                     "Busy Prepare admitted an APFS mutation")
        Fixture.reset()
        Fixture.nativeReady = false
        precondition(!access.changeMode(path: nativePath, mode: 0o755))
        precondition(!access.changeOwner(path: nativePath, uid: 501, gid: 501))
        precondition(Fixture.operations.isEmpty && Fixture.leaseBegins == 2 &&
                     Fixture.leaseEnds == 2 && Fixture.activeLeases == 0,
                     "Unprepared DarkSword admitted an APFS mutation")
        precondition(!access.isReadyForPermission())
        precondition(Fixture.leaseBegins == 3 && Fixture.leaseEnds == 3 && Fixture.activeLeases == 0)
        Fixture.reset()
        precondition(access.isReadyForPermission())
        precondition(Fixture.leaseBegins == 1 && Fixture.leaseEnds == 1 && Fixture.activeLeases == 0)

        let manager = EagleAccessManager.shared
        Fixture.reset()
        manager.dsready = false
        precondition(!EagleFilePermissionsServices.live.isReadyForPermission())
        precondition(!EagleFilePermissionsServices.live.changeMode(path: nativePath, mode: 0o755))
        precondition(Fixture.operations.isEmpty && Fixture.leaseBegins == 0,
                     "Unprepared selected engine reached the native permission adapter")
        manager.dsready = true
        manager.prepareEngine = FixtureEngine(filePermissions: nil)
        precondition(!EagleFilePermissionsServices.live.isReadyForPermission())
        precondition(!EagleFilePermissionsServices.live.changeOwner(path: nativePath, uid: 501, gid: 501))
        precondition(Fixture.operations.isEmpty && Fixture.leaseBegins == 0,
                     "Missing engine capability fell back to DarkSword")
        manager.prepareEngine = FixtureEngine(filePermissions: FixtureAlternativePermissions())
        precondition(EagleFilePermissionsServices.live.isReadyForPermission())
        precondition(EagleFilePermissionsServices.live.changeMode(path: nativePath, mode: 0o755))
        precondition(EagleFilePermissionsServices.live.changeOwner(path: nativePath, uid: 501, gid: 501))
        precondition(Fixture.operations == [
            .mode(nativePath, 0o755), .owner(nativePath, 501, 501),
        ] && Fixture.leaseBegins == 0, "Selected engine permissions were not used")
        manager.prepareEngine = FixtureEngine(filePermissions: EagleDarkSwordFilePermissions())
        Fixture.reset()
        precondition(EagleFilePermissionsServices.live.changeMode(path: nativePath, mode: 0o755))
        precondition(Fixture.operations == [.mode(nativePath, 0o755)] &&
                     Fixture.leaseBegins == 1 && Fixture.leaseEnds == 1,
                     "DarkSword permission route changed")

        let selected = root.appendingPathComponent("Icône 🦅.png")
        let neighbor = root.appendingPathComponent("keep.txt")
        let original = Data("original icon bytes".utf8)
        let replacement = Data("replacement icon 秋 🦅".utf8)
        let neighborBytes = Data("preserve neighboring content".utf8)
        try neighborBytes.write(to: neighbor)
        let app = EagleThemedApp(bundleIdentifier: "org.eagle.fixture")

        func prepare() throws {
            Fixture.reset()
            Fixture.selectedPath = selected.path
            try original.write(to: selected)
        }

        func expectBytes(_ expected: Data, at url: URL) throws {
            let actual = try Data(contentsOf: url)
            precondition(actual == expected)
        }

        func expectNeighbor() throws { try expectBytes(neighborBytes, at: neighbor) }

        func expectFailure(_ expectedDescription: String, action: () throws -> Void) {
            do {
                try action()
            } catch {
                let error = error as NSError
                precondition(error.domain == "IconThemer" && error.code == 6)
                precondition(error.localizedDescription == expectedDescription)
                return
            }
            preconditionFailure("Expected icon pipeline failure")
        }

        try prepare()
        try app.overwriteIcon(at: selected, data: replacement)
        precondition(Fixture.operations == [
            .owner(selected.path, 501, 501), .write(selected.path, replacement),
            .owner(selected.path, 33, 33), .readback(selected.path),
        ])
        try expectBytes(replacement, at: selected)
        try expectNeighbor()

        try prepare()
        Fixture.ownerResults = [-1]
        expectFailure("org.eagle.fixture: Could not prepare the icon file") {
            try app.overwriteIcon(at: selected, data: replacement)
        }
        precondition(Fixture.operations == [.owner(selected.path, 501, 501)])
        try expectBytes(original, at: selected)
        try expectNeighbor()

        try prepare()
        Fixture.writeResult = false
        expectFailure("org.eagle.fixture: Simulated overwrite failure") {
            try app.overwriteIcon(at: selected, data: replacement)
        }
        precondition(Fixture.operations == [
            .owner(selected.path, 501, 501), .write(selected.path, replacement),
        ])
        try expectBytes(original, at: selected)
        try expectNeighbor()

        try prepare()
        Fixture.ownerResults = [0, -1]
        expectFailure("org.eagle.fixture: Could not finalize the icon file") {
            try app.overwriteIcon(at: selected, data: replacement)
        }
        precondition(Fixture.operations == [
            .owner(selected.path, 501, 501), .write(selected.path, replacement),
            .owner(selected.path, 33, 33),
        ])
        try expectBytes(replacement, at: selected)
        try expectNeighbor()

        try prepare()
        Fixture.writeDifferentBytes = true
        expectFailure("org.eagle.fixture: Eagle could not verify \(selected.lastPathComponent) after writing it") {
            try app.overwriteIcon(at: selected, data: replacement)
        }
        precondition(Fixture.operations == [
            .owner(selected.path, 501, 501), .write(selected.path, replacement),
            .owner(selected.path, 33, 33), .readback(selected.path),
        ])
        try expectBytes(Fixture.wrongBytes, at: selected)
        try expectNeighbor()
        let remaining = try fm.contentsOfDirectory(atPath: root.path).sorted()
        precondition(remaining == [selected.lastPathComponent, neighbor.lastPathComponent].sorted())
        print("PASS: \(modeCases) mode, \(ownerCases) ownership and selected-engine permission gates; 5 icon cases preserve ordering, errors and neighboring bytes; native operations simulated")
    }
}
