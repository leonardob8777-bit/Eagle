import Foundation

enum FixtureFailure: Error {
    case install
    case restore
    case forbiddenDefault
}
nonisolated enum AnimatedWallpaperError: Error {
    case posterBoardUnavailable
}
@MainActor final class FixtureLog {
    func log(_ message: String) {}
}
@MainActor let globallogger = FixtureLog()

nonisolated final class RecordingPosterBoard: EaglePosterBoardAccess, @unchecked Sendable {
    let identifier = "fixture"
    let sourceCommit = "fixture"
    let maximumDescriptorsPerInstall: Int
    let canWrite: Bool
    let canRead: Bool
    let failOnCall: Int?
    let failRestore: Bool
    @MainActor var canAttemptAccess: Bool { true }
    var latestInstalledDestination: URL? { nil }

    // The fixture's recording state is shared with worker tasks.
    private let lock = NSRecursiveLock()
    private var recordedCalls: [String] = []
    private var recordedRestores: [URL] = []
    private var recordedDescriptors: [URL] = []
    var calls: [String] { lock.withLock { recordedCalls } }
    var restored: [URL] { lock.withLock { recordedRestores } }
    var descriptorPaths: [URL] { lock.withLock { recordedDescriptors } }

    init(maximumDescriptorsPerInstall: Int = 64, canWrite: Bool = true, canRead: Bool = true,
         failOnCall: Int? = nil, failRestore: Bool = false) {
        self.maximumDescriptorsPerInstall = maximumDescriptorsPerInstall
        self.canWrite = canWrite
        self.canRead = canRead
        self.failOnCall = failOnCall
        self.failRestore = failRestore
    }

    func diagnose(installationMethod: String) -> EaglePosterBoardDiagnosis {
        lock.lock()
        defer { lock.unlock() }
        recordedCalls.append("diagnose")
        return EaglePosterBoardDiagnosis(
            engine: identifier, sourceCommit: sourceCommit, machine: "fixture",
            version: "fixture", build: "fixture", installationMethod: installationMethod,
            appGroups: [], candidatePaths: [], detail: "fixture"
        )
    }
    func verifyAccess() throws -> EaglePosterBoardAccessResult {
        lock.lock()
        defer { lock.unlock() }
        recordedCalls.append("verify")
        return EaglePosterBoardAccessResult(
            canRead: canRead, canWrite: canWrite, writeProbeVerified: canWrite && canRead, detail: "fixture"
        )
    }
    func installDescriptor(_ descriptor: URL, provider: String) throws -> PosterBoardInstallResult {
        lock.lock()
        defer { lock.unlock() }
        let index = descriptorPaths.count
        precondition(provider == EagleTendiesProvider.collections)
        precondition(FileManager.default.fileExists(atPath: descriptor.path))
        recordedDescriptors.append(descriptor)
        recordedCalls.append("install-\(index)")
        if index == failOnCall { throw FixtureFailure.install }
        return PosterBoardInstallResult(
            destination: URL(fileURLWithPath: "/fixture/\(index)"),
            wasCreated: index != 1
        )
    }
    func restoreDescriptor(at destination: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        recordedRestores.append(destination)
        recordedCalls.append("restore")
        if failRestore { throw FixtureFailure.restore }
    }
}

// A default adapter must never be used by this fixture.
nonisolated struct EagleDarkSwordPosterBoardAccess: EaglePosterBoardAccess {
    let identifier = "forbidden"
    let sourceCommit = "fixture"
    let maximumDescriptorsPerInstall = 0
    @MainActor var canAttemptAccess: Bool { false }
    var latestInstalledDestination: URL? { nil }
    func diagnose(installationMethod: String) -> EaglePosterBoardDiagnosis { fatalError("Unexpected default adapter") }
    func verifyAccess() throws -> EaglePosterBoardAccessResult { throw FixtureFailure.forbiddenDefault }
    func installDescriptor(_ descriptor: URL, provider: String) throws -> PosterBoardInstallResult { throw FixtureFailure.forbiddenDefault }
    func restoreDescriptor(at destination: URL) throws { throw FixtureFailure.forbiddenDefault }
}

@main struct Checks {
    static func main() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let success = RecordingPosterBoard()
        let result = try TendiesInstaller.install(data: data, engine: success)
        precondition(result.installedCount == 2 && result.existingCount == 1)
        precondition(result.installedDestinations.map(\.path) == ["/fixture/0", "/fixture/2"])
        precondition(success.calls == ["diagnose", "verify", "install-0", "install-1", "install-2"])
        precondition(success.restored.isEmpty)
        precondition(success.descriptorPaths.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })

        let denied = RecordingPosterBoard(canWrite: false)
        do {
            _ = try TendiesInstaller.install(data: data, engine: denied)
            fatalError("Accepted access denial")
        } catch AnimatedWallpaperError.posterBoardUnavailable {}
        precondition(denied.calls == ["diagnose", "verify"])

        let writeOnly = RecordingPosterBoard(canRead: false)
        do {
            _ = try TendiesInstaller.install(data: data, engine: writeOnly)
            fatalError("Accepted a multi-descriptor package without a rollback route")
        } catch EagleWallpaperError.prepareRequiredForMultipleWallpapers {}
        precondition(writeOnly.calls == ["diagnose", "verify"] && writeOnly.restored.isEmpty,
                     "Write-only route must not begin a batch")

        let singleData = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
        let singleWriteOnly = RecordingPosterBoard(canRead: false)
        let singleResult = try TendiesInstaller.install(data: singleData, engine: singleWriteOnly)
        precondition(singleResult.installedCount == 1 &&
                     singleWriteOnly.calls == ["diagnose", "verify", "install-0"],
                     "Single-descriptor write-only import remains available")

        for failRestore in [false, true] {
            let failed = RecordingPosterBoard(failOnCall: 2, failRestore: failRestore)
            do {
                _ = try TendiesInstaller.install(data: data, engine: failed)
                fatalError("Accepted failed descriptor")
            } catch FixtureFailure.install where !failRestore {
            } catch EagleWallpaperError.restoreUnverified where failRestore {
            }
            precondition(failed.restored.map(\.path) == ["/fixture/0"])
            precondition(failed.calls == ["diagnose", "verify", "install-0", "install-1", "install-2", "restore"])
            precondition(failed.descriptorPaths.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        }

        let limited = RecordingPosterBoard(maximumDescriptorsPerInstall: 1)
        do {
            _ = try TendiesInstaller.install(data: data, engine: limited)
            fatalError("Accepted too many descriptors")
        } catch EagleWallpaperError.tooManyDescriptors {}
        precondition(limited.calls.isEmpty)

        EagleLocalization.chineseText = EagleChineseText.translate
        EagleLocalization.russianText = EagleRussianText.translate
        EagleLocalization.vietnameseText = EagleVietnameseText.translate
        let savedLanguage = UserDefaults.standard.object(forKey: EagleLanguage.storageKey)
        defer {
            if let savedLanguage {
                UserDefaults.standard.set(savedLanguage, forKey: EagleLanguage.storageKey)
            } else {
                UserDefaults.standard.removeObject(forKey: EagleLanguage.storageKey)
            }
        }
        let tooManyEntries = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3]))
        let messages: [(EagleLanguage, String)] = [
            (.english, "This wallpaper package has more than 4096 files or folders. Choose a smaller package."),
            (.spanish, "Este paquete de fondos contiene más de 4096 archivos o carpetas. Elige uno más pequeño."),
            (.chinese, "此壁纸包包含超过 4096 个文件或文件夹。请选择较小的包。"),
            (.russian, "В этом пакете обоев более 4096 файлов или папок. Выберите пакет поменьше."),
            (.vietnamese, "Gói hình nền này có hơn 4096 tệp hoặc thư mục. Hãy chọn gói nhỏ hơn.")
        ]
        for (language, expected) in messages {
            UserDefaults.standard.set(language.rawValue, forKey: EagleLanguage.storageKey)
            let early = RecordingPosterBoard()
            do {
                _ = try TendiesInstaller.install(data: tooManyEntries, engine: early)
                fatalError("Accepted too many ZIP entries")
            } catch EagleWallpaperError.tooManyArchiveEntries {
                precondition(EagleWallpaperError.tooManyArchiveEntries.localizedDescription == expected)
            }
            precondition(early.calls.isEmpty, "Archive limit must fail before engine access")
        }
        let malformed = RecordingPosterBoard()
        do {
            _ = try TendiesInstaller.install(data: Data("not a ZIP".utf8), engine: malformed)
            fatalError("Accepted malformed ZIP")
        } catch ZipError.corruptArchive(let reason) {
            precondition(reason != "ZIP entry count exceeds the import limit")
        }
        precondition(malformed.calls.isEmpty)
        print("PASS: access denial, batch/descriptor limits, selective rollback, early ZIP entry limit, five localized errors and other ZIP errors")
    }
}
