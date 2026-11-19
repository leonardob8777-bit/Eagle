import Foundation

nonisolated func requireSendable<T: Sendable>(_ value: T) {}

// This deliberately compiles outside MainActor with the project's default
// isolation enabled. Recovery records need no UI, manager or access engine.
nonisolated func pureModelCheck() throws {
    let file = CompleteStyleFileSnapshot(path: "/cache/東京/á.png", data: Data([0, 1, 255]))
    var snapshot = CompleteStyleUndoSnapshot(
        createdAt: Date(timeIntervalSince1970: 1_700_000_000), previousActiveName: nil,
        previousActivePackID: nil, previousVisualPackID: nil, passcodeFiles: [file],
        cardFile: nil, installedWallpaperPaths: [], changedComponents: []
    )
    snapshot.changedLiveConfiguration = false
    requireSendable(file); requireSendable(snapshot)
    let decoded = try PropertyListDecoder().decode(
        CompleteStyleUndoSnapshot.self, from: PropertyListEncoder().encode(snapshot)
    )
    precondition(decoded.passcodeFiles[0].data == file.data && decoded.changedLiveConfiguration == false)
}

@MainActor enum RecoveryModelChecks {
    static var cases = 0
    static let optionalKeys = [
        "transactionID", "displayName", "previousActiveName", "previousActivePackID", "previousVisualPackID",
        "cardFile", "wallpaperDirectoriesToRestore", "wallpaperFilesToRestore", "previousDockCapacity",
        "previousIconThemeNames", "previousIconShape", "changedLiveConfiguration",
    ]
    static func require(_ value: @autoclosure () throws -> Bool, _ message: String) {
        do { let ok = try value(); precondition(ok, "FAIL: " + message) }
        catch { preconditionFailure("FAIL: \(message): \(error)") }
    }
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
        return try encoder.encode(value)
    }
    static func object(_ data: Data) throws -> Any {
        try PropertyListSerialization.propertyList(from: data, format: nil)
    }
    static func same(_ a: Data, _ b: Data) throws -> Bool {
        let first = try object(a); let second = try object(b)
        if let first = first as? NSDictionary, let second = second as? NSDictionary { return first.isEqual(second) }
        if let first = first as? NSArray, let second = second as? NSArray { return first.isEqual(second) }
        return false
    }
    static func base() -> CompleteStyleUndoSnapshot {
        CompleteStyleUndoSnapshot(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000), previousActiveName: nil,
            previousActivePackID: nil, previousVisualPackID: nil,
            passcodeFiles: [
                .init(path: "/cache/東京/á.png", data: Data([0, 1, 255])),
                .init(path: "/cache/東京/á.png", data: Data([2, 3])),
                .init(path: "", data: Data()),
            ], cardFile: nil,
            installedWallpaperPaths: ["/poster/B", "/poster/A", "/poster/B"],
            changedComponents: ["passcode", "wallpaper", "future-component"]
        )
    }
    static func referenceBase() -> ReferenceCompleteStyleUndoSnapshot {
        ReferenceCompleteStyleUndoSnapshot(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000), previousActiveName: nil,
            previousActivePackID: nil, previousVisualPackID: nil,
            passcodeFiles: [
                .init(path: "/cache/東京/á.png", data: Data([0, 1, 255])),
                .init(path: "/cache/東京/á.png", data: Data([2, 3])),
                .init(path: "", data: Data()),
            ], cardFile: nil,
            installedWallpaperPaths: ["/poster/B", "/poster/A", "/poster/B"],
            changedComponents: ["passcode", "wallpaper", "future-component"]
        )
    }
    static func checkUndo(_ bytes: Data, format: PropertyListSerialization.PropertyListFormat) throws {
        var actualFormat = PropertyListSerialization.PropertyListFormat.openStep
        _ = try PropertyListSerialization.propertyList(from: bytes, options: [], format: &actualFormat)
        require(actualFormat == format, "fixture lost its requested plist format")
        let current = try PropertyListDecoder().decode(CompleteStyleUndoSnapshot.self, from: bytes)
        let frozen = try PropertyListDecoder().decode(ReferenceCompleteStyleUndoSnapshot.self, from: bytes)
        require(try same(encode(current), encode(frozen)), "decoded recovery fields differ from frozen definitions")
        let currentReload = try PropertyListDecoder().decode(CompleteStyleUndoSnapshot.self, from: encode(frozen))
        let frozenReload = try PropertyListDecoder().decode(ReferenceCompleteStyleUndoSnapshot.self, from: encode(current))
        require(try same(encode(currentReload), encode(frozenReload)), "cross-version roundtrip changed fields")
        require(current.passcodeFiles.count == 3 && current.passcodeFiles[0].data == Data([0, 1, 255]), "file order/data changed")
        require(current.installedWallpaperPaths == ["/poster/B", "/poster/A", "/poster/B"], "path order or duplicates changed")
        cases += 1
    }
    static func scenarios() throws {
        require(try same(encode(base()), encode(referenceBase())), "all-nil model construction differs")
        let baseObject = try object(encode(base())) as! [String: Any]
        let values: [String: Any] = [
            "transactionID": "10203040-5060-4070-8090-A0B0C0D0E0F0", "displayName": "Mi diseño · 東京",
            "previousActiveName": "", "previousActivePackID": "future-pack", "previousVisualPackID": "neon",
            "cardFile": ["path": "/wallet/🦅.png", "data": Data([3, 0, 255])],
            "wallpaperDirectoriesToRestore": ["/poster/Z", "/poster/A"],
            "wallpaperFilesToRestore": [["path": "/poster/東京.bin", "data": Data([5, 6])]],
            "previousDockCapacity": 0, "previousIconThemeNames": ["東京", "", "東京"],
            "previousIconShape": "future-shape", "changedLiveConfiguration": false,
        ]
        require(Set(values.keys) == Set(optionalKeys), "an optional field lacks a fixture")
        var objects = [baseObject]
        for key in optionalKeys { var one = baseObject; one[key] = values[key]; objects.append(one) }
        var full = baseObject; values.forEach { full[$0.key] = $0.value }; objects.append(full)
        var trueFlag = full; trueFlag["changedLiveConfiguration"] = true; objects.append(trueFlag)
        var emptyArrays = full
        emptyArrays["wallpaperDirectoriesToRestore"] = [String]()
        emptyArrays["wallpaperFilesToRestore"] = [[String: Any]]()
        emptyArrays["previousIconThemeNames"] = [String](); objects.append(emptyArrays)
        var future = full; future["unknownFutureKey"] = ["blob": Data([8, 9]), "version": 7]; objects.append(future)
        for value in objects {
            for format in [PropertyListSerialization.PropertyListFormat.binary, .xml] {
                try checkUndo(PropertyListSerialization.data(fromPropertyList: value, format: format, options: 0), format: format)
            }
        }
        for key in ["createdAt", "passcodeFiles", "installedWallpaperPaths", "changedComponents"] {
            var invalid = baseObject; invalid.removeValue(forKey: key)
            let bytes = try PropertyListSerialization.data(fromPropertyList: invalid, format: .binary, options: 0)
            require((try? PropertyListDecoder().decode(CompleteStyleUndoSnapshot.self, from: bytes)) == nil, "current model accepted a missing required field")
            require((try? PropertyListDecoder().decode(ReferenceCompleteStyleUndoSnapshot.self, from: bytes)) == nil, "reference accepted a missing required field")
            cases += 1
        }
        let originals = base().passcodeFiles
        let reference = referenceBase().passcodeFiles
        require(try same(encode(originals), encode(reference)), "original-file array fields differ")
        for format in [PropertyListSerialization.PropertyListFormat.binary, .xml] {
            let bytes = try PropertyListSerialization.data(fromPropertyList: object(encode(originals)), format: format, options: 0)
            let current = try PropertyListDecoder().decode([CompleteStyleFileSnapshot].self, from: bytes)
            let frozen = try PropertyListDecoder().decode([ReferenceCompleteStyleFileSnapshot].self, from: bytes)
            require(try same(encode(current), encode(frozen)), "original-file array roundtrip changed")
            cases += 1
        }
    }
}

@main enum RecoveryModelsMain {
    @MainActor static func main() throws {
        try pureModelCheck()
        try RecoveryModelChecks.scenarios()
        print("PASS: \(RecoveryModelChecks.cases) recovery model cases; binary/XML compatibility, all optional fields, unknown keys, strict required fields and nonisolated Sendable values")
    }
}
