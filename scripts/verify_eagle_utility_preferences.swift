import Foundation
import SwiftUI

@MainActor private struct LegacyTokenHost {
    @AppStorage var token: String
    init(defaults: UserDefaults) {
        _token = AppStorage(wrappedValue: "", "lara.sbx.issuedToken", store: defaults)
    }
}

@main private enum UtilityPreferenceChecks {
    static let token = "eagle.sbx.issuedToken"
    static let pending = "eagle.iconThemes.pendingFixup"
    static let oldToken = "lara.sbx.issuedToken"
    static let oldPending = "lara.iconThemes.pendingFixup"
    static var count = 0
    static var suite: String { CommandLine.arguments[1] }
    static var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    static func require(_ condition: @autoclosure () throws -> Bool, _ message: String) {
        do { let result = try condition(); precondition(result, "FAIL: " + message) }
        catch { preconditionFailure("FAIL: \(message): \(error)") }
    }

    static func bytes(_ defaults: UserDefaults, _ key: String) throws -> Data? {
        guard let value = defaults.object(forKey: key) else { return nil }
        return try PropertyListSerialization.data(fromPropertyList: ["value": value], format: .binary, options: 0)
    }

    static func run(_ action: (UserDefaults) throws -> Void) throws {
        let d = defaults; d.removePersistentDomain(forName: suite)
        d.set("neighbor", forKey: "unrelated.fixture")
        try action(d)
        require(d.string(forKey: "unrelated.fixture") == "neighbor", "unrelated preference changed")
        count += 1
    }

    static func constructor(_ d: UserDefaults) -> ToolStorageHost {
        let access = EagleToolsAccess()
        let host = ToolStorageHost(access: access, defaults: d)
        require(access.readinessReads == 0 && access.tokenRequests == 0, "import consulted native access or issued a token")
        return host
    }

    static func suiteCases() throws {
        let tokenValues: [Any?] = [nil, "", "saved-token-🦅/東京", NSNumber(value: 17), NSNumber(value: true),
                                   Data([0, 1]), ["wrong": "type"], ["array"]]
        for value in tokenValues {
            try run { d in
                if let value { d.set(value, forKey: oldToken) }
                let before = try bytes(d, oldToken)
                let expected = LegacyTokenHost(defaults: d).token
                let host = constructor(d)
                require(host.token == expected, "legacy token presentation changed")
                require(d.object(forKey: token) != nil, "absence did not establish current authority")
                require(try bytes(d, oldToken) == before, "legacy token changed")
                require(d.object(forKey: pending) == nil, "token import touched pending state")
            }
        }
        for current in tokenValues.dropFirst() {
            try run { d in
                d.set(current!, forKey: token); d.set("older-token", forKey: oldToken)
                let before = try bytes(d, token); let legacy = try bytes(d, oldToken)
                let expected = EagleUtilityPreferences.issuedToken(defaults: d)
                let host = constructor(d)
                require(host.token == expected, "current token resolved through legacy")
                require(try bytes(d, token) == before && bytes(d, oldToken) == legacy, "current malformed/empty token was rewritten")
            }
        }
        let pendingValues: [Any?] = [nil, false, true, NSNumber(value: 3), "YES", "0", "broken", Data([1]), ["wrong": "type"]]
        for value in pendingValues {
            try run { d in
                if let value { d.set(value, forKey: oldPending) }
                let expected = d.bool(forKey: oldPending); let before = try bytes(d, oldPending)
                EagleUtilityPreferences.migratePendingIconFixup(defaults: d)
                require(d.bool(forKey: pending) == expected, "legacy pending behavior changed")
                require(d.object(forKey: pending) != nil, "missing pending state has no authority")
                require(try bytes(d, oldPending) == before, "legacy pending state changed")
                require(d.object(forKey: token) == nil, "pending import touched token")
            }
        }
        for current in pendingValues.dropFirst() {
            try run { d in
                d.set(current!, forKey: pending); d.set(true, forKey: oldPending)
                let before = try bytes(d, pending); let expected = d.bool(forKey: pending)
                EagleUtilityPreferences.migratePendingIconFixup(defaults: d)
                require(d.bool(forKey: pending) == expected, "current pending state fell back")
                require(try bytes(d, pending) == before, "current malformed/false pending state was rewritten")
                require(d.bool(forKey: oldPending), "old pending state was cleared")
            }
        }
        try run { d in
            d.set("old", forKey: oldToken); d.set(true, forKey: oldPending)
            let host = constructor(d)
            EagleUtilityPreferences.migratePendingIconFixup(defaults: d)
            host.token = ""
            d.set(false, forKey: pending)
            d.set("changed old token", forKey: oldToken)
            EagleUtilityPreferences.migrateIssuedToken(defaults: d)
            EagleUtilityPreferences.migratePendingIconFixup(defaults: d)
            require(constructor(d).token.isEmpty && !d.bool(forKey: pending), "clear revived legacy state")
            require(d.string(forKey: oldToken) == "changed old token" && d.bool(forKey: oldPending), "clear modified legacy evidence")
        }
        try run { d in
            d.set("old", forKey: oldToken); d.set(true, forKey: oldPending)
            d.set("", forKey: token); d.set(false, forKey: pending)
            EagleUtilityPreferences.migrateIssuedToken(defaults: d)
            EagleUtilityPreferences.migratePendingIconFixup(defaults: d)
            require(constructor(d).token.isEmpty && !d.bool(forKey: pending), "setter-before-import revived old values")
        }
        try run { d in
            d.set("old", forKey: oldToken)
            let host = constructor(d); host.token = "fresh"
            require(constructor(d).token == "fresh" && d.string(forKey: oldToken) == "old", "AppStorage wrote the legacy field")
        }
        require(EagleUtilityPreferences.issuedTokenKey == token && EagleUtilityPreferences.pendingIconFixupKey == pending,
                "persistent key contract changed")
        print("PASS: \(count) utility preference cases; actual token AppStorage, malformed/current authority, legacy preservation, field isolation and clear")
    }

    static func phase(_ mode: String) throws {
        let d = defaults
        if mode == "import" {
            d.removePersistentDomain(forName: suite)
            d.set("saved-token", forKey: oldToken); d.set(true, forKey: oldPending)
            require(constructor(d).token == "saved-token", "process import lost token")
            EagleUtilityPreferences.migratePendingIconFixup(defaults: d)
            require(d.bool(forKey: pending), "process import lost pending state")
        } else if mode == "reopen-and-clear" {
            require(constructor(d).token == "saved-token" && d.bool(forKey: pending), "process readback changed values")
            let host = constructor(d); host.token = ""
            d.set(false, forKey: pending)
        } else if mode == "reopen-empty" {
            EagleUtilityPreferences.migratePendingIconFixup(defaults: d)
            require(constructor(d).token.isEmpty && !d.bool(forKey: pending), "process reopen revived legacy state")
            require(d.string(forKey: oldToken) == "saved-token" && d.bool(forKey: oldPending), "process clear changed original state")
        } else { preconditionFailure("Unknown phase") }
        d.synchronize()
        print("PASS: utility preference process \(mode)")
    }

    static func main() throws {
        let mode = CommandLine.arguments[2]
        if mode == "cleanup" { defaults.removePersistentDomain(forName: suite); defaults.synchronize(); return }
        if mode == "suite" { try suiteCases() } else { try phase(mode) }
    }
}
