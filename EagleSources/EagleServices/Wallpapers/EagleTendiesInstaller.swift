import Foundation

nonisolated struct TendiesInstallResult: Sendable {
    let installedCount: Int
    let existingCount: Int
    let installedDestinations: [URL]
}

nonisolated enum TendiesInstaller {
    static let maximumCompressedSize = EagleTendiesPackage.maximumCompressedSize

    static func install(
        data: Data,
        engine: any EaglePosterBoardAccess
    ) throws -> TendiesInstallResult {
        do {
            return try EagleTendiesPackage.withDescriptors(
                data: data,
                maximumDescriptorsPerInstall: engine.maximumDescriptorsPerInstall,
                log: { log($0) }
            ) { descriptors in
                let method = UserDefaults.standard.string(forKey: "eagle.posterBoard.installationMethod") ?? "unknown"
                let diagnosis = engine.diagnose(installationMethod: method)
                log("(posterboard diagnosis) \(diagnosis.report)")
                let providers = Set(descriptors.map(\.extensionIdentifier)).sorted()
                log("(posterboard access) engine=\(engine.identifier) phase=verify.begin providers=\(providers.joined(separator: ","))")
                let access: EaglePosterBoardAccessResult
                do { access = try engine.verifyAccess() }
                catch {
                    log("(posterboard access) engine=\(engine.identifier) phase=verify.end verified=NO error=\(error.localizedDescription)")
                    throw error
                }
                guard access.canWrite else { throw AnimatedWallpaperError.posterBoardUnavailable }
                // A saved-UUID route can move an item into PosterBoard but cannot
                // read or remove it. Do not start a batch that could be left half installed.
                guard access.canRead || descriptors.count == 1 else {
                    throw EagleWallpaperError.prepareRequiredForMultipleWallpapers
                }
                log("(wallpaper) engine=\(engine.identifier), writeProbeVerified=\(access.writeProbeVerified), " +
                    "access=\(access.detail)")

                var installed: [URL] = []
                var existingCount = 0
                do {
                    for descriptor in descriptors {
                        log(
                            "(wallpaper) preparing \(descriptor.url.lastPathComponent) for \(descriptor.extensionIdentifier)"
                        )
                        // A fresh identity lets PosterBoard recognize each imported descriptor.
                        try EagleTendiesPackage.randomize(descriptor: descriptor.url, log: log)
                        let result = try engine.installDescriptor(descriptor.url,
                                                                  provider: descriptor.extensionIdentifier)
                        log("(wallpaper) descriptor sent to \(result.destination.lastPathComponent), " +
                            "accessCanRead=\(access.canRead), created=\(result.wasCreated)")
                        if result.wasCreated {
                            installed.append(result.destination)
                        } else {
                            existingCount += 1
                        }
                    }
                    return TendiesInstallResult(
                        installedCount: installed.count,
                        existingCount: existingCount,
                        installedDestinations: installed
                    )
                } catch {
                    var recoveryFailed = false
                    for destination in installed {
                        do {
                            try engine.restoreDescriptor(at: destination)
                        } catch {
                            recoveryFailed = true
                        }
                    }
                    if recoveryFailed { throw EagleWallpaperError.restoreUnverified }
                    throw error
                }
            }
        } catch ZipError.corruptArchive(let message)
            where message == "ZIP entry count exceeds the import limit" {
            throw EagleWallpaperError.tooManyArchiveEntries
        } catch let error as EagleTendiesPackageError {
            switch error {
            case .invalidPackage: throw EagleWallpaperError.invalidPackage
            case .packageTooLarge: throw EagleWallpaperError.packageTooLarge
            case .noDescriptors: throw EagleWallpaperError.noDescriptors
            case .tooManyDescriptors: throw EagleWallpaperError.tooManyDescriptors
            case .unsupportedExtension: throw EagleWallpaperError.unsupportedExtension
            }
        }
    }

    private static func log(_ message: String) {
        Task { @MainActor in
            globallogger.log(message)
        }
    }
}
