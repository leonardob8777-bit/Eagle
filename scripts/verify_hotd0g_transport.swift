import Darwin
import Foundation

// Host doubles replace only the iOS entitlement/XPC boundary. The production
// transport's path, fd, size, readback and carrier-state logic runs unchanged.
private var carrier: Data?
func hd_set_carrier(_ bookmark: Data?) { carrier = bookmark }
func hd_carrier_status_for_bookmark(_ bookmark: Data) -> [String: Any] {
    ["hasFpid": bookmark == Data([1]),
     "fpid": bookmark == Data([1]) ? "fp:/blob/com.apple.FileProvider.LocalStorage/domain/item" : ""]
}
func hd_signing_info() -> [String: Any] {
    ["applicationIdentifier": "TEAM.eagle", "bundleMismatch": false, "profilePresent": true]
}
func hd_grant_path(_ path: String) -> [String: Any] { ["ok": true, "stage": "done"] }

@main
struct VerifyHotd0gTransport {
    static func expectFailure(_ name: String, _ body: () throws -> Void) {
        do {
            try body()
            fatalError("FAIL: \(name) unexpectedly succeeded")
        } catch is EagleHotd0gTransport.Failure {
            print("PASS: \(name)")
        } catch {
            fatalError("FAIL: \(name) returned \(error)")
        }
    }

    static func main() throws {
        guard let root = ProcessInfo.processInfo.environment["EAGLE_HOTD0G_TEST_ROOT"] else {
            fatalError("missing disposable fixture root")
        }
        let fm = FileManager.default
        let caches = root + "/Caches"
        let telephony = caches + "/TelephonyUI-8"
        let passes = root + "/Passes/Cards/sample.pkpass"
        try fm.createDirectory(atPath: telephony, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: passes, withIntermediateDirectories: true)
        let key = telephony + "/en-1-native--white.png"
        let future = caches + "/TelephonyUI-256/first/second"
        try fm.createDirectory(atPath: future, withIntermediateDirectories: true)
        let futureKey = future + "/en-1-native--white.png"
        let deep = future + "/third/fourth/fifth/sixth"
        try fm.createDirectory(atPath: deep, withIntermediateDirectories: true)
        let deepKey = deep + "/en-2-native--white.png"
        let card = passes + "/cardBackgroundCombined@2x.png"
        try Data([1, 2, 3]).write(to: URL(fileURLWithPath: key))
        try Data([9, 8, 7]).write(to: URL(fileURLWithPath: futureKey))
        try Data([6]).write(to: URL(fileURLWithPath: deepKey))
        try Data([4, 5]).write(to: URL(fileURLWithPath: card))

        let access = EagleHotd0gTransport.shared
        expectFailure("no carrier blocks grants") { try access.grantDirectory(path: caches) }
        try access.setCarrier(bookmark: Data([1]))
        let generation = access.generation
        expectFailure("invalid replacement preserves active carrier") {
            try access.setCarrier(bookmark: Data([2]))
        }
        precondition(access.hasCarrier && access.generation == generation)
        try access.grantDirectory(path: telephony)
        let names = try access.listDirectory(path: caches, maxEntries: 4)
        let size = try access.fileSize(path: key)
        let originalKey = try access.readExact(path: key, maxBytes: 3)
        precondition(names == ["TelephonyUI-256", "TelephonyUI-8"] && size == 3 && originalKey == Data([1, 2, 3]))
        let futureData = try access.readExact(path: futureKey, maxBytes: 3)
        precondition(futureData == Data([9, 8, 7]))
        let deepData = try access.readExact(path: deepKey, maxBytes: 1)
        precondition(deepData == Data([6]))
        print("PASS: nested cache and future generation")
        try access.overwriteExisting(path: key, data: Data([7, 8]), maxBytes: 3)
        let writtenKey = try access.readExact(path: key, maxBytes: 3)
        let cardData = try access.readExact(path: card, maxBytes: 2)
        precondition(writtenKey == Data([7, 8]) && cardData == Data([4, 5]))
        let keyWritable = try access.canOverwriteExisting(path: key, maxBytes: 3)
        precondition(keyWritable)
        print("PASS: bounded existing-file write and readback")

        // A failed write must leave a nonempty file so the verified original
        // can still be restored after an interruption.
        EagleHotd0gTransport.testWriteLimit = 0
        expectFailure("interrupted before first byte preserves target") {
            try access.overwriteExisting(path: key, data: Data([9, 9, 9]), maxBytes: 3)
        }
        EagleHotd0gTransport.testWriteLimit = nil
        let preserved = try access.readExact(path: key, maxBytes: 3)
        precondition(preserved == Data([7, 8]))
        EagleHotd0gTransport.testWriteLimit = 1
        expectFailure("interrupted short write leaves recoverable target") {
            try access.overwriteExisting(path: key, data: Data([9, 9, 9]), maxBytes: 3)
        }
        EagleHotd0gTransport.testWriteLimit = nil
        let partial = try access.readExact(path: key, maxBytes: 3)
        precondition(partial == Data([9, 8]))
        try access.overwriteExisting(path: key, data: Data([7, 8]), maxBytes: 3)
        let recovered = try access.readExact(path: key, maxBytes: 3)
        precondition(recovered == Data([7, 8]))
        print("PASS: interrupted writes remain recoverable")

        let emptyKey = telephony + "/en-3-native--white.png"
        try Data().write(to: URL(fileURLWithPath: emptyKey))
        let emptyIdentity = try access.fileIdentity(path: emptyKey)
        let keyIdentity = try access.fileIdentity(path: key)
        precondition(emptyIdentity != keyIdentity)
        let ordinaryEmptyWritable = try access.canOverwriteExisting(path: emptyKey, maxBytes: 3)
        precondition(!ordinaryEmptyWritable)
        expectFailure("empty write probe needs original inode") {
            _ = try access.canOverwriteExisting(
                path: emptyKey, maxBytes: 3, allowEmptyTarget: true
            )
        }
        let wrongEmptyWritable = try access.canOverwriteExisting(
            path: emptyKey, maxBytes: 3, allowEmptyTarget: true,
            expectedIdentity: keyIdentity
        )
        precondition(!wrongEmptyWritable)
        let boundEmptyWritable = try access.canOverwriteExisting(
            path: emptyKey, maxBytes: 3, allowEmptyTarget: true,
            expectedIdentity: emptyIdentity
        )
        precondition(boundEmptyWritable)
        let untouchedEmptySize = try access.fileSize(path: emptyKey)
        precondition(untouchedEmptySize == 0)
        expectFailure("empty read requires explicit recovery mode") {
            _ = try access.readExact(path: emptyKey, maxBytes: 3)
        }
        let emptyData = try access.readExact(path: emptyKey, maxBytes: 3,
                                             allowEmpty: true, expectedIdentity: emptyIdentity)
        precondition(emptyData.isEmpty)
        expectFailure("ordinary write refuses empty target") {
            try access.overwriteExisting(path: emptyKey, data: Data([7]), maxBytes: 3)
        }
        expectFailure("empty write requires bound identity") {
            try access.overwriteExisting(path: emptyKey, data: Data([7]), maxBytes: 3,
                                         allowEmptyTarget: true)
        }
        expectFailure("empty write refuses different inode") {
            try access.overwriteExisting(path: emptyKey, data: Data([7]), maxBytes: 3,
                                         allowEmptyTarget: true, expectedIdentity: keyIdentity)
        }
        try access.overwriteExisting(path: emptyKey, data: Data([7]), maxBytes: 3,
                                     allowEmptyTarget: true, expectedIdentity: emptyIdentity)
        let recoveredEmpty = try access.readExact(path: emptyKey, maxBytes: 3,
                                                   expectedIdentity: emptyIdentity)
        precondition(recoveredEmpty == Data([7]))
        print("PASS: zero-byte recovery requires original inode")

        expectFailure("outside feature denied") {
            try access.grantDirectory(path: root + "/Preferences")
        }
        expectFailure("broad Library grant denied") {
            try access.grantDirectory(path: root)
        }
        expectFailure("broad Passes grant denied") {
            try access.grantDirectory(path: root + "/Passes")
        }
        expectFailure("noncanonical generation denied") {
            try access.grantDirectory(path: caches + "/TelephonyUI-008")
        }
        expectFailure("excess cache depth denied") {
            try access.grantDirectory(path: future + "/3/4/5/6/7")
        }
        expectFailure("path traversal denied") {
            _ = try access.readExact(path: telephony + "/../secret.png", maxBytes: 10)
        }
        expectFailure("size limit enforced") {
            _ = try access.readExact(path: key, maxBytes: 1)
        }
        expectFailure("missing file never created") {
            try access.overwriteExisting(path: telephony + "/missing.png",
                                         data: Data([1]), maxBytes: 10)
        }
        precondition(!fm.fileExists(atPath: telephony + "/missing.png"))
        print("PASS: missing file remained absent")

        let external = root + "/external.png"
        try Data([9]).write(to: URL(fileURLWithPath: external))
        let link = telephony + "/en-2-native--white.png"
        try fm.createSymbolicLink(atPath: link, withDestinationPath: external)
        expectFailure("symlink target refused") {
            _ = try access.readExact(path: link, maxBytes: 10)
        }
        let linkWritable = try access.canOverwriteExisting(path: link, maxBytes: 10)
        precondition(!linkWritable)
        let linkedDirectory = telephony + "/linked"
        try fm.createSymbolicLink(atPath: linkedDirectory, withDestinationPath: future)
        expectFailure("intermediate symlink refused") {
            _ = try access.readExact(path: linkedDirectory + "/en-1-native--white.png",
                                     maxBytes: 10)
        }
        let oldGeneration = access.generation
        try access.setCarrier(bookmark: Data([1]))
        expectFailure("stale carrier cannot read") {
            _ = try access.readExact(path: key, maxBytes: 10,
                                     expectedGeneration: oldGeneration)
        }
        expectFailure("stale carrier cannot grant") {
            try access.grantDirectory(path: telephony,
                                      expectedGeneration: oldGeneration)
        }
        expectFailure("stale carrier cannot write") {
            try access.overwriteExisting(path: key, data: Data([1]), maxBytes: 10,
                                         expectedGeneration: oldGeneration)
        }
        let stillOriginal = try access.readExact(path: key, maxBytes: 10)
        precondition(stillOriginal == Data([7, 8]))
        access.clearCarrier()
        precondition(!access.hasCarrier && access.generation != generation)
        expectFailure("cleared carrier blocks new reads") {
            _ = try access.readExact(path: key, maxBytes: 10)
        }
        print("PASS: carrier generation and clearing")
    }
}
