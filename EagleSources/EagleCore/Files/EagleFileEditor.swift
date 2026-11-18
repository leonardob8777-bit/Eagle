// File editing state and save preparation extracted from FileView.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

nonisolated enum EagleFileSaveResult: Equatable {
    case saved
    case invalidPropertyList
    case writeFailed
    case editUnavailable
}

nonisolated struct EagleFileEditor {
    private(set) var isEditing = false
    private(set) var isEditable = false
    var text = ""
    private(set) var originalText = ""

    mutating func receive(text: String, editable: Bool) {
        self.text = text
        originalText = text
        isEditable = editable
    }

    mutating func beginEditing() -> Bool {
        guard isEditable else { return false }
        isEditing = true
        text = originalText
        return true
    }

    mutating func save(path: String, write: (Data) -> Bool) -> EagleFileSaveResult {
        guard isEditing && isEditable else { return .editUnavailable }
        let data: Data
        if path.hasSuffix(".plist") {
            do {
                let obj = try PropertyListSerialization.propertyList(
                    from: Data(text.utf8),
                    options: [],
                    format: nil
                )
                data = try PropertyListSerialization.data(
                    fromPropertyList: obj,
                    format: .binary,
                    options: 0
                )
            } catch {
                return .invalidPropertyList
            }
        } else {
            data = Data(text.utf8)
        }

        guard write(data) else { return .writeFailed }
        isEditing = false
        originalText = text
        return .saved
    }
}
