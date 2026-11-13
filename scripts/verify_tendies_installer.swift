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

nonisolated final class RecordingPosterBoard: EaglePosterBoardAccess {
    let identifier = "fixture"
    let sourceCommit = "fixture"
    var maximumDescriptorsPerInstall = 64
    @MainActor var canAttemptAccess: Bool { true }
    var canWrite = true
    var failOnCall: Int?
    var failRestore = false
    var calls: [String] = []
    var restored: [URL] = []
    var descriptorPaths: [URL] = []
    var latestInstalledDestination: URL? { nil }

    func diagnose(installationMethod: String) -> EaglePosterBoardDiagnosis {
        calls.append("diagnose")
        return EaglePosterBoardDiagnosis(
            engine: identifier, sourceCommit: sourceCommit, machine: "fixture",
            version: "fixture", build: "fixture", installationMethod: installationMethod,
            appGroups: [], candidatePaths: [], detail: "fixture"
        )
    }
    func verifyAccess() throws -> EaglePosterBoardAccessResult {
        calls.append("verify")
        return EaglePosterBoardAccessResult(
            canRead: true, canWrite: canWrite, writeProbeVerified: canWrite, detail: "fixture"
        )
    }
    func installDescriptor(_ descriptor: URL, provider: String) throws -> PosterBoardInstallResult {
        let index = descriptorPaths.count
        precondition(provider == EagleTendiesProvider.collections)
        precondition(FileManager.default.fileExists(atPath: descriptor.path))
        descriptorPaths.append(descriptor)
        calls.append("install-\(index)")
        if index == failOnCall { throw FixtureFailure.install }
        return PosterBoardInstallResult(
            destination: URL(fileURLWithPath: "/fixture/\(index)"),
            wasCreated: index != 1
        )
    }
    func restoreDescriptor(at destination: URL) throws {
        restored.append(destination)
        calls.append("restore")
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

        let denied = RecordingPosterBoard()
        denied.canWrite = false
        do {
            _ = try TendiesInstaller.install(data: data, engine: denied)
            fatalError("Accepted access denial")
        } catch AnimatedWallpaperError.posterBoardUnavailable {}
        precondition(denied.calls == ["diagnose", "verify"])

        for failRestore in [false, true] {
            let failed = RecordingPosterBoard()
            failed.failOnCall = 2
            failed.failRestore = failRestore
            do {
                _ = try TendiesInstaller.install(data: data, engine: failed)
                fatalError("Accepted failed descriptor")
            } catch FixtureFailure.install {}
            precondition(failed.restored.map(\.path) == ["/fixture/0"])
            precondition(failed.calls == ["diagnose", "verify", "install-0", "install-1", "install-2", "restore"])
            precondition(failed.descriptorPaths.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        }

        let limited = RecordingPosterBoard()
        limited.maximumDescriptorsPerInstall = 1
        do {
            _ = try TendiesInstaller.install(data: data, engine: limited)
            fatalError("Accepted too many descriptors")
        } catch EagleWallpaperError.tooManyDescriptors {}
        precondition(limited.calls.isEmpty)
        print("PASS: access denial, descriptor limit, existing/new counts, selective rollback, original error and temporary cleanup")
    }
}
