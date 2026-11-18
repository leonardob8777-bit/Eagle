import Foundation

nonisolated struct EagleSystemColorChannels: Sendable {
    let r: UInt8
    let g: UInt8
    let b: UInt8
    let a: UInt8
}

nonisolated enum EagleSystemColorPatchError: LocalizedError {
    case changedColorCount
    case invalidOffset

    var errorDescription: String? {
        switch self {
        case .changedColorCount:
            return "Color list changed. Reload before applying."
        case .invalidOffset:
            return "Color offset is no longer valid. Reload before applying."
        }
    }
}

/// Prepares bytes in memory; callers own file lifetime and access authorization.
nonisolated enum EagleSystemColorPatch {
    static func prepare(
        original: Data,
        entries: inout [EagleSystemColorEntry],
        colors: [EagleSystemColorChannels]
    ) throws -> Data {
        guard colors.count == entries.count else {
            throw EagleSystemColorPatchError.changedColorCount
        }
        // Preserve the editor's existing draft update order, including on failure.
        for i in entries.indices {
            entries[i].r = colors[i].r
            entries[i].g = colors[i].g
            entries[i].b = colors[i].b
            entries[i].a = colors[i].a
        }
        var patched = original
        for entry in entries {
            guard entry.coloroff >= 0, entry.coloroff <= patched.count - 4 else {
                throw EagleSystemColorPatchError.invalidOffset
            }
            patched[entry.coloroff] = entry.b
            patched[entry.coloroff + 1] = entry.g
            patched[entry.coloroff + 2] = entry.r
            patched[entry.coloroff + 3] = entry.a
        }
        return patched
    }
}
