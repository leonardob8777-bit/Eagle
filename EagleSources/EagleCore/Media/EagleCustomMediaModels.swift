import CoreGraphics
import Foundation

/// User-owned media stays in Eagle's app container until a separate, verified
/// system-effect operation explicitly consumes it.
nonisolated enum EagleCustomMediaSurface: String, Codable, CaseIterable, Hashable, Sendable {
    case island
    case dock
    case card
}

nonisolated enum EagleCustomMediaKind: String, Codable, Hashable, Sendable {
    case photo
    case video
    case gif
}

nonisolated enum EagleCustomMediaFormat: String, Codable, Hashable, Sendable {
    case jpeg
    case png
    case gif
    case mov
    case mp4
    case m4v

    var kind: EagleCustomMediaKind {
        switch self {
        case .jpeg, .png: .photo
        case .gif: .gif
        case .mov, .mp4, .m4v: .video
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: "jpg"
        default: rawValue
        }
    }
}

nonisolated enum EagleCustomMediaCropMode: String, Codable, CaseIterable, Hashable, Sendable {
    case fill
    case fit
}

nonisolated struct EagleCustomMediaEdit: Codable, Equatable, Sendable {
    var scale: Double
    var offsetX: Double
    var offsetY: Double
    var opacity: Double
    var cropMode: EagleCustomMediaCropMode
    var loop: Bool

    init(
        scale: Double = 1,
        offsetX: Double = 0,
        offsetY: Double = 0,
        opacity: Double = 1,
        cropMode: EagleCustomMediaCropMode = .fill,
        loop: Bool = true
    ) {
        self.scale = scale
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.opacity = opacity
        self.cropMode = cropMode
        self.loop = loop
    }

    var isValid: Bool {
        scale.isFinite && (1...3).contains(scale) &&
        offsetX.isFinite && (-1...1).contains(offsetX) &&
        offsetY.isFinite && (-1...1).contains(offsetY) &&
        opacity.isFinite && (0...1).contains(opacity)
    }
}

nonisolated struct EagleCustomMediaAsset: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let surface: EagleCustomMediaSurface
    let format: EagleCustomMediaFormat
    let pixelWidth: Int
    let pixelHeight: Int
    let byteCount: Int64
    let duration: Double?
    let createdAt: Date
    var edit: EagleCustomMediaEdit

    var kind: EagleCustomMediaKind { format.kind }

    /// The names are derived from a UUID and a closed format enum. No filename
    /// supplied by Photos or Files is ever joined to the library directory.
    var mediaURL: URL {
        EagleCustomMediaPolicy.defaultRoot
            .appendingPathComponent("Assets", isDirectory: true)
            .appendingPathComponent(id.uuidString)
            .appendingPathExtension(format.fileExtension)
    }

    var thumbnailURL: URL {
        EagleCustomMediaPolicy.defaultRoot
            .appendingPathComponent("Thumbnails", isDirectory: true)
            .appendingPathComponent(id.uuidString)
            .appendingPathExtension("jpg")
    }
}

nonisolated enum EagleCustomMediaPolicy {
    static let maxPhotoInputBytes: Int64 = 24 * 1_048_576
    static let maxGIFInputBytes: Int64 = 12 * 1_048_576
    static let maxVideoInputBytes: Int64 = 120 * 1_048_576
    static let maxThumbnailBytes: Int64 = 512 * 1024
    static let maxSourceDimension = 12_000
    static let maxSourcePixels = 64_000_000
    static let maxSavedDimension = 4_096
    static let maxSavedPixels = 16_000_000
    static let photoDecodeDimension = 2_560
    static let thumbnailDimension = 480
    static let maxGIFFrames = 90
    static let maxDuration: Double = 30
    static let maxAssetsPerSurface = 40
    static let maxBytesPerSurface: Int64 = 512 * 1_048_576

    static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EagleCustomMedia", isDirectory: true)
    }

    static func validDimensions(width: Int, height: Int, source: Bool) -> Bool {
        let limit = source ? maxSourceDimension : maxSavedDimension
        let pixels = source ? maxSourcePixels : maxSavedPixels
        return width > 0 && height > 0 && width <= limit && height <= limit &&
            width <= pixels / height
    }
}

/// The exact Dock frame sent to the Gallery renderer. Preview uses this same
/// canvas ratio on iPhone and iPad, including split-screen layouts.
nonisolated enum EagleCustomMediaDockCanvas {
    static let pixelWidth = 1146
    static let pixelHeight = 318

    static func previewSize(available: CGSize) -> CGSize {
        guard available.width.isFinite, available.height.isFinite,
              available.width > 0, available.height > 0 else { return .zero }
        let aspect = CGFloat(pixelWidth) / CGFloat(pixelHeight)
        let width = min(available.width, available.height * aspect)
        return CGSize(width: width, height: width / aspect)
    }
}

/// A successful Aura or Scene operation can replace imported artwork on just
/// one SpringBoard surface. Retire only that surface's active-media identity;
/// an unverified native result must leave its recovery marker untouched.
nonisolated enum EagleCustomMediaActiveIdentity {
    private static let islandKeys = (
        id: "eagle.customMedia.activeIslandID",
        pid: "eagle.customMedia.activeIslandSpringBoardPID"
    )
    private static let dockKeys = (
        id: "eagle.customMedia.activeDockID",
        pid: "eagle.customMedia.activeDockSpringBoardPID"
    )

    private static func keys(for surface: EagleCustomMediaSurface) -> (id: String, pid: String)? {
        switch surface {
        case .island: islandKeys
        case .dock: dockKeys
        case .card: nil
        }
    }

    static func markVerified(
        id: UUID,
        surface: EagleCustomMediaSurface,
        springBoardPID: Int32,
        defaults: UserDefaults = .standard
    ) {
        guard springBoardPID > 0, let keys = keys(for: surface) else { return }
        // If execution stops between writes, a retained ID has a conservative
        // process identity. A PID without an ID does not mark an asset active.
        defaults.set(Int(springBoardPID), forKey: keys.pid)
        defaults.set(id.uuidString, forKey: keys.id)
    }

    static func protectedPID(
        for surface: EagleCustomMediaSurface,
        defaults: UserDefaults = .standard
    ) -> Int {
        guard let keys = keys(for: surface) else { return 0 }
        // Existing installations only have the shared PID. Once a dedicated
        // receipt exists, malformed or zero values must fail closed.
        return defaults.object(forKey: keys.pid) == nil
            ? defaults.integer(forKey: "eagle.auraStudio.activeSpringBoardPID")
            : defaults.integer(forKey: keys.pid)
    }

    static func retireVerifiedReplacement(
        flags: UInt32,
        defaults: UserDefaults = .standard
    ) {
        if flags & 1 != 0 {
            defaults.removeObject(forKey: islandKeys.id)
            defaults.removeObject(forKey: islandKeys.pid)
        }
        if flags & (1 << 5) != 0 {
            defaults.removeObject(forKey: dockKeys.id)
            defaults.removeObject(forKey: dockKeys.pid)
        }
    }
}

nonisolated enum EagleCustomMediaError: Error, Equatable {
    case unsupportedFormat
    case fileTooLarge
    case invalidImage
    case invalidVideo
    case invalidDimensions
    case durationExceeded
    case libraryFull
    case invalidEdit
    case libraryUnavailable
    case assetMissing
}
