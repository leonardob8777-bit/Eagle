import Foundation

nonisolated enum EagleComposerSourceKind: String, Codable, Sendable {
    case photo = "Foto"
    case video = "Video"
}

nonisolated struct EagleComposerStoredTone: Codable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    init(_ tone: CompleteStyleTone) {
        red = tone.red
        green = tone.green
        blue = tone.blue
    }

    var tone: CompleteStyleTone {
        CompleteStyleTone(red: red, green: green, blue: blue)
    }
}

nonisolated struct EagleSavedComposition: Codable, Identifiable, Sendable {
    let id: UUID
    let createdAt: Date
    let name: String
    let sourceKind: EagleComposerSourceKind
    let matchedPackID: String
    let intensityRawValue: String?
    let tones: [EagleComposerStoredTone]
    let thumbnail: Data

    var intensity: EagleComposerIntensity {
        intensityRawValue.flatMap(EagleComposerIntensity.init(rawValue:)) ?? .balanced
    }
}
