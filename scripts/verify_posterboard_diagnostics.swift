import Foundation

@MainActor final class FixtureLogger {
    func log(_ message: String) {}
}
@MainActor let globallogger = FixtureLogger()

nonisolated enum FixtureError: LocalizedError {
    case denied
    case restore
    var errorDescription: String? { self == .denied ? "Access denied" : "Restore failed" }
}

nonisolated final class RecordingAccess: EaglePosterBoardAccess, @unchecked Sendable {
    let identifier: String
    let sourceCommit = "reference"
    let maximumDescriptorsPerInstall = 1
    @MainActor var canAttemptAccess: Bool { true }
    var latestInstalledDestination: URL? { nil }
    private let lock = NSLock()
    private var events: [String] = []
    let failure: String?
    init(identifier: String = "fixture", failure: String? = nil) {
        self.identifier = identifier
        self.failure = failure
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }
    private func record(_ value: String) {
        lock.lock()
        defer { lock.unlock() }
        events.append(value)
    }
    func diagnose(installationMethod: String) -> EaglePosterBoardDiagnosis {
        record("diagnose:" + installationMethod)
        return EaglePosterBoardDiagnosis(
            engine: identifier, sourceCommit: sourceCommit, machine: "fixture",
            version: "fixture", build: "fixture", installationMethod: installationMethod,
            appGroups: [], candidatePaths: ["/candidate"], detail: "read-only"
        )
    }
    func verifyAccess() throws -> EaglePosterBoardAccessResult {
        record("verify")
        if failure == "verify" ||
            (failure == "after" && snapshot().filter { $0 == "verify" }.count == 2) {
            throw FixtureError.denied
        }
        return EaglePosterBoardAccessResult(
            canRead: true, canWrite: true, writeProbeVerified: true, detail: "verified"
        )
    }
    func installDescriptor(_ descriptor: URL, provider: String) throws -> PosterBoardInstallResult {
        fatalError("Diagnostics must not install")
    }
    func restoreDescriptor(at destination: URL) throws {
        record("restore:" + destination.path)
        if failure == "restore" { throw FixtureError.restore }
    }
}

@main struct Checks {
    @MainActor static func main() async {
        EagleLocalization.chineseText = EagleChineseText.translate
        EagleLocalization.russianText = EagleRussianText.translate
        EagleLocalization.vietnameseText = EagleVietnameseText.translate
        UserDefaults.standard.setVolatileDomain(
            [EagleLanguage.storageKey: EagleLanguage.english.rawValue],
            forName: UserDefaults.argumentDomain
        )
        var logs: [String] = []
        let service = EaglePosterBoardDiagnosticService(record: { logs.append($0) })
        let readOnly = RecordingAccess()
        let report = await service.diagnose(engine: readOnly, method: "sideload")
        precondition(report.contains("access=NOT_TESTED"))
        precondition(readOnly.snapshot() == ["diagnose:sideload"])
        precondition(logs.count == 1 && logs[0] == "(posterboard diagnosis) " + report)

        logs = []
        let verified = RecordingAccess()
        let detail = await service.verify(engine: verified, method: "signed")
        precondition(detail == "verified")
        precondition(verified.snapshot() == ["diagnose:signed", "verify"])
        precondition(logs.last == "(posterboard access) engine=fixture probeVerified=true canInstall=true verified")

        logs = []
        let denied = RecordingAccess(failure: "verify")
        let error = await service.verify(engine: denied, method: "signed")
        precondition(error == "Access denied")
        precondition(logs.last == "(posterboard access) engine=fixture verified=NO error=Access denied")

        let destination = URL(fileURLWithPath: "/receipt/item")
        for failure in [nil, "verify", "restore", "after"] as [String?] {
            logs = []
            let engine = RecordingAccess(failure: failure)
            let result = await service.restore(engine: engine, destination: destination, method: "signed")
            switch failure {
            case "verify":
                precondition(engine.snapshot() == ["diagnose:signed", "verify"])
                precondition(result == "Access denied")
            case "restore":
                precondition(engine.snapshot() == ["diagnose:signed", "verify", "restore:/receipt/item"])
                precondition(result == "Restore failed")
            case "after":
                precondition(engine.snapshot() == ["diagnose:signed", "verify", "restore:/receipt/item", "verify"])
                precondition(result == "Access denied")
            default:
                precondition(engine.snapshot() == ["diagnose:signed", "verify", "restore:/receipt/item", "verify"])
                precondition(result == "Restore request for item returned without error. The exact descriptor removal and visible wallpaper effect are unverified. Access before: verified. Access after: verified.")
            }
            precondition(logs.count == 2)
        }
        let lara = RecordingAccess(identifier: "lara")
        let recoveredLara = await service.restore(engine: lara, destination: destination, method: "prepared-lara")
        precondition(lara.snapshot() == ["diagnose:prepared-lara", "verify", "restore:/receipt/item", "verify"])
        precondition(recoveredLara.contains("owned files remain in Eagle's recovery folder") &&
                     recoveredLara.contains("Check Wallpapers for the visible result"))
        let languageChecks: [(EagleLanguage, String, String, String)] = [
            (.english, "are unverified", "Access before", "Access after"),
            (.spanish, "No se han comprobado", "Acceso antes", "Acceso después"),
            (.chinese, "尚未确认", "访问前", "访问后"),
            (.russian, "не подтверждены", "Доступ до", "Доступ после"),
            (.vietnamese, "Chưa xác minh", "Truy cập trước", "Truy cập sau")
        ]
        for (language, uncertainty, beforeLabel, afterLabel) in languageChecks {
            UserDefaults.standard.setVolatileDomain(
                [EagleLanguage.storageKey: language.rawValue],
                forName: UserDefaults.argumentDomain
            )
            precondition(EagleLocalization.language == language)
            logs = []
            let engine = RecordingAccess()
            let message = await service.restore(
                engine: engine, destination: destination, method: "signed"
            )
            precondition(engine.snapshot() == ["diagnose:signed", "verify", "restore:/receipt/item", "verify"])
            precondition(message.contains("item") && message.contains(uncertainty))
            precondition(message.contains("\(beforeLabel): verified."))
            precondition(message.contains("\(afterLabel): verified."))
            precondition(!message.hasPrefix("Removed "))
            precondition(logs.last == "(posterboard restore) \(message)")
        }
        UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
        for adapter in ["kamui", "worse_query"] {
            logs = []
            let paused = RecordingAccess(identifier: adapter)
            let pauseMessage = await service.restore(
                engine: paused, destination: destination, method: "signed"
            )
            precondition(paused.snapshot() == ["diagnose:signed"])
            precondition(pauseMessage == EagleWallpaperError.experimentalRestorePaused.localizedDescription)
            precondition(logs.last == "(posterboard restore) paused=YES engine=\(adapter)")
        }
        print("PASS: diagnosis, selective restore order, honest five-language success report and failure propagation")
    }
}
