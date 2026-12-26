import Foundation

/// Pure pass.json decoding and suffix preparation. The Wallet view retains
/// original-backup, write, cache and restoration decisions.
nonisolated struct EagleWalletPassDocument {
    private let fields: [String: Any]

    init?(data: Data) {
        guard let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        self.fields = fields
    }

    var suffix: String? {
        fields["primaryAccountSuffix"] as? String
    }

    var name: String? {
        let name = (fields["organizationName"] ?? fields["description"]) as? String
        return name.flatMap { $0.isEmpty ? nil : $0 }
    }

    func settingSuffix(_ input: String) -> (data: Data, trimmed: String)? {
        var changed = fields
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            changed.removeValue(forKey: "primaryAccountSuffix")
        } else {
            changed["primaryAccountSuffix"] = trimmed
        }
        guard let data = try? JSONSerialization.data(
            withJSONObject: changed,
            options: [.prettyPrinted, .sortedKeys]
        ) else {
            return nil
        }
        return (data, trimmed)
    }
}
