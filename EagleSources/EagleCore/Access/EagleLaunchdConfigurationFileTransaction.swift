import Foundation

/// A transaction edits only the named launchd overrides. The transport owns
/// its lease and lock for this entire call, including backup and rollback.
nonisolated enum EagleLaunchdConfigurationFileTransaction {
    static let maximumBytes = 16 * 1024 * 1024
    static let targetPath = "/private/var/db/com.apple.xpc.launchd/disabled.plist"
    static let otaLabels = [
        "com.apple.mobile.softwareupdated", "com.apple.OTATaskingAgent",
        "com.apple.softwareupdateservicesd", "com.apple.mobile.NRDUpdated",
    ]
    static let screenTimeLabels = [
        "com.apple.ScreenTimeAgent", "com.apple.UsageTrackingAgent",
        "com.apple.homed", "com.apple.familycircled",
    ]

    struct IO: Sendable {
        let readComplete: @Sendable () -> Data?
        let writeComplete: @Sendable (Data) -> Bool
        let persistBackup: @Sendable (Data) -> Bool
    }

    enum Result: Equatable {
        case verified
        case unchanged
        case rejected
        case rolledBack
        case recoveryRequired

        var succeeded: Bool { self == .verified || self == .unchanged }
    }

    static func dictionary(_ data: Data) -> [String: Any]? {
        guard !data.isEmpty, data.count <= maximumBytes else { return nil }
        return (try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil
        )) as? [String: Any]
    }

    static func configuration(_ data: Data, labels: [String]) -> EagleLaunchdConfigurationState? {
        guard validLabels(labels), let plist = dictionary(data) else { return nil }
        let count = labels.filter { (plist[$0] as? Bool) == true }.count
        switch count {
        case 0: return .configuredEnabled
        case labels.count: return .configuredDisabled
        default: return .partial(disabled: count, total: labels.count)
        }
    }

    private static func validLabels(_ labels: [String]) -> Bool {
        let allowed = Set(otaLabels + screenTimeLabels)
        return !labels.isEmpty && Set(labels).count == labels.count &&
            labels.allSatisfy { allowed.contains($0) }
    }

    static func replacement(_ original: Data, labels: [String], disabled: Bool) -> Data? {
        guard validLabels(labels), var desired = dictionary(original) else { return nil }
        let before = NSDictionary(dictionary: desired)
        for label in labels {
            if disabled { desired[label] = true }
            else { desired.removeValue(forKey: label) }
        }
        if before.isEqual(to: desired) { return original }

        // XML permits trailing whitespace. Binary plists do not permit bytes
        // after their trailer, so a binary replacement must already fit exactly.
        var candidate: Data?
        if var xml = try? PropertyListSerialization.data(
            fromPropertyList: desired, format: .xml, options: 0
        ), xml.count <= original.count {
            xml.append(Data(repeating: 0x0a, count: original.count - xml.count))
            candidate = xml
        } else if let binary = try? PropertyListSerialization.data(
            fromPropertyList: desired, format: .binary, options: 0
        ), binary.count == original.count {
            candidate = binary
        }
        guard let candidate, candidate.count == original.count,
              let checked = dictionary(candidate),
              NSDictionary(dictionary: checked).isEqual(to: desired) else { return nil }
        return candidate
    }

    static func apply(labels: [String], disabled: Bool, io: IO) -> Result {
        guard let original = io.readComplete(),
              let desired = replacement(original, labels: labels, disabled: disabled)
        else { return .rejected }
        if desired == original { return .unchanged }
        // Recheck after the durable backup so a concurrent external edit is
        // rejected before this app overwrites the saved configuration.
        guard io.persistBackup(original), io.readComplete() == original else { return .rejected }

        let reported = io.writeComplete(desired)
        if reported, io.readComplete() == desired { return .verified }
        if io.readComplete() == original { return .rolledBack }
        _ = io.writeComplete(original)
        return io.readComplete() == original ? .rolledBack : .recoveryRequired
    }
}
