import Foundation

/// What Eagle has on the Island or on the Dock right now, for Eagle System to show. It only reads what the
/// galleries and Aura Studio saved, with their own rule: it counts while the Home Screen they changed is
/// still the one running (`isCurrent` answers for the process they noted down).
nonisolated enum EagleSurfaceTheme: Equatable {
    /// A theme of Island Gallery's or Dock Gallery's online collection.
    case gallery(id: String)
    /// An Island style that comes inside Eagle, by its native mode.
    case style(mode: Int)
    /// One of the person's own files.
    case own(UUID)
    case aura(EagleAuraStudioMode, red: Int, green: Int, blue: Int)
    /// Eagle changed it, but what it holds has no name here.
    case other

    /// Everything that is read here, to know when it has changed.
    static func saved(defaults: UserDefaults = .standard) -> [String] {
        let colours = ["Island", "Dock"].flatMap { surface in
            ["Mode", "Red", "Green", "Blue"].map { "auraStudio.active\(surface)\($0)" }
        }
        let pages = ["homeLabelColor", "homeIconNeon"].flatMap { ["\($0).activeSpringBoardPID", "\($0).activePageCount"] }
        return (["auraStudio.activeFlags", "auraStudio.activeSpringBoardPID", "islandGallery.activeLiveID",
                 "dockGallery.activeRemoteID", "customMedia.activeDockID"] + colours + pages)
            .map { defaults.string(forKey: "eagle." + $0) ?? "" }
    }

    static func onIsland(defaults: UserDefaults = .standard, isCurrent: (Int) -> Bool) -> EagleSurfaceTheme? {
        guard isOn(1, defaults: defaults, isCurrent: isCurrent) else { return nil }
        let mode = defaults.integer(forKey: "eagle.auraStudio.activeIslandMode")
        switch mode {
        case 36:
            let id = defaults.string(forKey: "eagle.islandGallery.activeLiveID") ?? "singularity-live"
            guard id.hasPrefix("custom-") else { return .gallery(id: id) }
            return UUID(uuidString: String(id.dropFirst("custom-".count))).map { .own($0) } ?? .other
        case 9...14, 32...34:
            return .style(mode: mode)
        default:
            return aura(mode, "Island", defaults: defaults)
        }
    }

    static func onDock(defaults: UserDefaults = .standard, isCurrent: (Int) -> Bool) -> EagleSurfaceTheme? {
        guard isOn(1 << 5, defaults: defaults, isCurrent: isCurrent) else { return nil }
        let mode = defaults.integer(forKey: "eagle.auraStudio.activeDockMode")
        if mode == 35 {
            let id = defaults.string(forKey: "eagle.dockGallery.activeRemoteID") ?? ""
            if !id.isEmpty { return .gallery(id: id) }
            return defaults.string(forKey: "eagle.customMedia.activeDockID")
                .flatMap(UUID.init(uuidString:)).map { .own($0) } ?? .other
        }
        if let id = EagleDockGalleryStoredSelection.remoteID(forLegacyMode: mode) { return .gallery(id: id) }
        return aura(mode, "Dock", defaults: defaults)
    }

    /// How many Home pages hold a colour or a light that Eagle gave to the app names or to the icons.
    static func homePages(_ tool: String, defaults: UserDefaults = .standard, isRunning: (Int) -> Bool) -> Int {
        guard isRunning(defaults.integer(forKey: "eagle.\(tool).activeSpringBoardPID")) else { return 0 }
        return min(max(defaults.integer(forKey: "eagle.\(tool).activePageCount"), 0), 32)
    }

    private static func isOn(_ flag: UInt32, defaults: UserDefaults, isCurrent: (Int) -> Bool) -> Bool {
        EagleStoredThemeValues.flags(defaults.integer(forKey: "eagle.auraStudio.activeFlags")) & flag != 0 &&
            isCurrent(defaults.integer(forKey: "eagle.auraStudio.activeSpringBoardPID"))
    }

    private static func aura(_ mode: Int, _ surface: String, defaults: UserDefaults) -> EagleSurfaceTheme {
        guard let mode = EagleAuraStudioMode(rawValue: mode), !mode.isPhotoTexture else { return .other }
        let colour = ["Red", "Green", "Blue"].map {
            min(max(defaults.integer(forKey: "eagle.auraStudio.active\(surface)\($0)"), 0), 255)
        }
        return .aura(mode, red: colour[0], green: colour[1], blue: colour[2])
    }
}
