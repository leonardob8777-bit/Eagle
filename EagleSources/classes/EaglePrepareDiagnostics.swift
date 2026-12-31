import SwiftUI
import UIKit
import Combine
import Darwin

/// Passive, user-triggered diagnostics for Prepare and Apply.
///
/// A report is assembled only after the user asks for one. Prepare writes one
/// tiny durable checkpoint only at broad phase boundaries. The galleries save
/// its bounded Apply history before/after the renderer, never inside it.
@MainActor
final class EaglePrepareDiagnostics: ObservableObject {
    static let shared = EaglePrepareDiagnostics()

    @Published private(set) var reportURL: URL?
    @Published private(set) var isCreatingReport = false
    @Published private(set) var reportError: String?

    private init() {}

    func createReport() {
        guard !isCreatingReport else { return }

        isCreatingReport = true
        reportError = nil

        let metadata = Self.metadata()
        let attemptCheckpoint = EagleApplyAttemptJournal.shared.diagnosticText() + "\n\n" +
            EaglePrepareAttemptJournal.diagnosticText() + "\n\n" +
            (EagleTerminusAttemptJournal.latestSummary() ??
             "Terminus kernel check checkpoints: none") + "\n\n" +
            (EagleTerminusAttemptJournal.latestSummary(kind: .remote) ??
             "Terminus remote checkpoints: none")
        DispatchQueue.global(qos: .utility).async {
            do {
                let url = try Self.writeReport(
                    metadata: metadata,
                    attemptCheckpoint: attemptCheckpoint
                )
                DispatchQueue.main.async {
                    self.reportURL = url
                    self.isCreatingReport = false
                }
            } catch {
                DispatchQueue.main.async {
                    self.reportError = error.localizedDescription
                    self.isCreatingReport = false
                }
            }
        }
    }

    nonisolated private static func writeReport(
        metadata: String,
        attemptCheckpoint: String
    ) throws -> URL {
        let manager = FileManager.default
        let documents = try manager.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let files = EagleLogFiles(directory: documents)
        let source = files.current
        let previousSessions = files.previousSessions()
        let destinationFolder = documents.appendingPathComponent(
            "EaglePrepareReports",
            isDirectory: true
        )

        try manager.createDirectory(
            at: destinationFolder,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        let documentsFD = documents.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard documentsFD >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { _ = Darwin.close(documentsFD) }
        let folderName = "EaglePrepareReports"
        let reportsFD = folderName.withCString {
            Darwin.openat(documentsFD, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard reportsFD >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { _ = Darwin.close(reportsFD) }

        let logText = readTail(source, maximumBytes: 256 * 1024)
        let previousLogText = previousSessions.first.map { readTail($0, maximumBytes: 256 * 1024) }
            ?? "<not available>"
        let olderLogText = previousSessions.dropFirst().first.map { readTail($0, maximumBytes: 256 * 1024) }
            ?? "<not available>"
        let report = """
        Eagle Prepare and Apply Diagnostic
        Generated only after the user requested this report.
        Report creation never starts automatically and adds no live Prepare observer.
        Prepare updates one small checkpoint only outside native access.
        Apply checkpoints are the last saved boundaries; an unfinished record does not identify a crash cause.

        \(metadata)

        \(attemptCheckpoint)

        Older app session (may be unrelated; last 256 KB, addresses redacted)
        ----------------------------------------------------------------------
        \(redact(olderLogText))

        Previous app session (may be unrelated; last 256 KB, addresses redacted)
        -------------------------------------------------------------------------
        \(redact(previousLogText))

        Current app session (last 256 KB, addresses redacted)
        -----------------------------------------------------
        \(redact(logText))
        """

        let reportData = Data(report.utf8)
        guard !reportData.isEmpty, reportData.count <= 1024 * 1024 else {
            throw CocoaError(.fileWriteOutOfSpace)
        }

        // Stage privately with the report's data-protection class, then move
        // into the opened directory. A replaced Documents pathname cannot
        // redirect publication or make a collision overwrite another report.
        let staging = try manager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let stagingFD = staging.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard stagingFD >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { _ = Darwin.close(stagingFD) }
        let temporaryName = "EaglePrepareReport-\(UUID().uuidString).tmp"
        let temporary = staging.appendingPathComponent(temporaryName)
        try reportData.write(to: temporary, options: [
            .atomic, .completeFileProtectionUntilFirstUserAuthentication,
        ])
        defer { try? manager.removeItem(at: temporary) }

        let filenameStem = "Eagle-Prepare-Diagnostic-\(filenameTimestamp())"
        var publishedName: String?
        for sequence in 1...1_000 {
            let name = sequence == 1 ? "\(filenameStem).txt" : "\(filenameStem)-\(sequence).txt"
            let result = temporaryName.withCString { source in
                name.withCString { target in
                    Darwin.renameatx_np(stagingFD, source, reportsFD, target, UInt32(RENAME_EXCL))
                }
            }
            if result == 0 {
                publishedName = name
                break
            }
            guard errno == EEXIST else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        guard let publishedName else { throw CocoaError(.fileWriteOutOfSpace) }
        let destination = destinationFolder.appendingPathComponent(publishedName)
        func requireVisibleFolder() throws {
            var opened = stat()
            var visible = stat()
            let visibleResult = folderName.withCString {
                fstatat(documentsFD, $0, &visible, AT_SYMLINK_NOFOLLOW)
            }
            guard fstat(reportsFD, &opened) == 0, visibleResult == 0,
                  opened.st_dev == visible.st_dev, opened.st_ino == visible.st_ino else {
                _ = publishedName.withCString { unlinkat(reportsFD, $0, 0) }
                throw CocoaError(.fileWriteNoPermission)
            }
        }
        // A failed publication must not prune older reports, even when the
        // original directory was moved after its descriptor was opened.
        try requireVisibleFolder()
        pruneReports(in: reportsFD, keeping: 10, preserving: publishedName)
        try requireVisibleFolder()
        return destination
    }

    nonisolated private static func readTail(
        _ url: URL,
        maximumBytes: Int
    ) -> String {
        // Open the final path without following links. Documents can contain
        // files supplied through file sharing, but a diagnostic report must
        // only include an actual log file at the selected path.
        let descriptor = url.path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else {
            return "<not available>"
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var status = stat()
        guard fstat(descriptor, &status) == 0,
              status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            return "<not available>"
        }

        do {
            let end = try handle.seekToEnd()
            let count = min(max(1, maximumBytes), 1024 * 1024)
            let limit = UInt64(count)
            if end > limit {
                try handle.seek(toOffset: end - limit)
            } else {
                try handle.seek(toOffset: 0)
            }
            let chunk = try handle.read(upToCount: count + 1) ?? Data()
            let data = chunk.count <= count ? chunk : Data(chunk.suffix(count))
            return String(decoding: data, as: UTF8.self)
        } catch {
            return "<could not read: \(error.localizedDescription)>"
        }
    }

    nonisolated private static func pruneReports(
        in folderFD: Int32,
        keeping limit: Int,
        preserving protectedName: String
    ) {
        guard limit > 0 else { return }
        let scanFD = Darwin.openat(folderFD, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard scanFD >= 0 else { return }
        guard let directory = fdopendir(scanFD) else {
            _ = Darwin.close(scanFD)
            return
        }
        defer { closedir(directory) }
        var reports: [(name: String, seconds: Int, nanoseconds: Int)] = []
        while let entry = readdir(directory) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { bytes -> String in
                let length = bytes.firstIndex(of: 0) ?? bytes.count
                return String(decoding: bytes.prefix(length), as: UTF8.self)
            }
            guard name.hasPrefix("Eagle-Prepare-Diagnostic-"),
                  name.lowercased().hasSuffix(".txt") else {
                continue
            }
            var info = stat()
            let result = name.withCString { fstatat(folderFD, $0, &info, AT_SYMLINK_NOFOLLOW) }
            guard result == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
                continue
            }
            reports.append((name, Int(info.st_mtimespec.tv_sec), Int(info.st_mtimespec.tv_nsec)))
        }
        reports.sort {
            ($0.seconds, $0.nanoseconds, $0.name) > ($1.seconds, $1.nanoseconds, $1.name)
        }
        var retained = 1
        for report in reports where report.name != protectedName {
            if retained < limit {
                retained += 1
            } else {
                _ = report.name.withCString { unlinkat(folderFD, $0, 0) }
            }
        }
    }

    private static func metadata() -> String {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let machine = machineIdentifier()
        let systemBuild = sysctlString("kern.osversion") ?? "unknown"
        let support = eagleSupportAssessment(
            version: os,
            machine: machine,
            systemBuild: systemBuild == "unknown" ? nil : systemBuild
        )
        let locale = Locale.current.identifier
        let launchContext = islcruntime() ? "LiveContainer" : "native app"
        let terminusPreflight: String
        if EagleTerminusProfile.resolve(for: EagleAccessContext(
            version: os,
            machine: machine,
            systemBuild: systemBuild == "unknown" ? nil : systemBuild
        )) != nil {
            let observed = EagleTerminusSpringBoardCapturePreflight()
            terminusPreflight = """
            Terminus SpringBoard demo route: \(observed.demoRoute.rawValue) (0=none, 1=legacy24B156, 2=duo24A94425, 3=duo24A446, 4=duo24A446Phone16)
            Terminus native lease acquired: \(observed.nativeLeaseAcquired)
            Terminus kernel session ready at report time: \(observed.kernelSessionReady)
            Terminus mapped read/write at report time: \(observed.mappedKernelRead)/\(observed.mappedKernelWrite)
            SpringBoard PID observed at report time: \(observed.observedSpringBoardPID)
            """
        } else {
            terminusPreflight = "Terminus SpringBoard preflight: no exact profile"
        }

        return """
        App: Eagle \(version) (\(build))
        Eagle module UUID (binary only): \(EagleExecutableIdentity.currentUUID)
        Host executable UUID (binary only): \(EagleExecutableIdentity.hostUUID)
        Device: \(machine)
        iOS: \(os.majorVersion).\(os.minorVersion).\(os.patchVersion) (\(systemBuild))
        Selected access route: \(EagleSupportSnapshot.accessRouteText(version: os, machine: machine, systemBuild: systemBuild == "unknown" ? nil : systemBuild))
        Legacy Prepare support: \(EaglePrepareSupportDescription.text(support, simulator: isSimulator))
        \(terminusPreflight)
        \(EagleSupportSnapshot.runtimeText(manager: .shared, version: os, simulator: isSimulator, modelIdentifier: devicemachine()))
        \(EagleHotd0gAccessState.shared.diagnosticText())
        Launch context: \(launchContext)
        Locale: \(locale)
        Generated: \(ISO8601DateFormatter().string(from: Date()))
        """
    }

    private static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    nonisolated private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0,
              size > 1, size <= 4_096 else {
            return nil
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else {
            return nil
        }
        let length = buffer.firstIndex(of: 0) ?? buffer.count
        return String(decoding: buffer[..<length].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    nonisolated private static func machineIdentifier() -> String {
        var info = utsname()
        uname(&info)
        let capacity = MemoryLayout.size(ofValue: info.machine)
        return withUnsafePointer(to: &info.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                let length = strnlen($0, capacity)
                let bytes = UnsafeRawPointer($0).assumingMemoryBound(to: UInt8.self)
                return String(
                    decoding: UnsafeBufferPointer(start: bytes, count: length),
                    as: UTF8.self
                )
            }
        }
    }

    nonisolated private static func redact(_ input: String) -> String {
        var output = input

        let patterns = [
            #"0x[0-9a-fA-F]{6,}"#,
            #"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"#
        ]

        for pattern in patterns {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(output.startIndex..., in: output)
            output = expression.stringByReplacingMatches(
                in: output,
                range: range,
                withTemplate: pattern.hasPrefix("0x") ? "<address>" : "<uuid>"
            )
        }

        return output
    }

    nonisolated private static func filenameTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }
}

struct EaglePrepareCrashReportCard: View {
    @ObservedObject private var diagnostics = EaglePrepareDiagnostics.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)

                Text(EagleLocalization.text(
                    en: "Prepare and Apply diagnostics",
                    es: "Diagnóstico de Preparar y Aplicar"
                ))
                    .font(.subheadline.weight(.semibold))

                Spacer(minLength: 0)
            }

            Text(EagleLocalization.text(
                en: "If Prepare or Apply fails, or the device restarts, create and share this report.",
                es: "Si Preparar o Aplicar falla, o el dispositivo se reinicia, crea y comparte este reporte."
            ))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let url = diagnostics.reportURL {
                ShareLink(item: url) {
                    Label(
                        EagleLocalization.text(en: "Share Diagnostic Report", es: "Compartir reporte de diagnóstico"),
                        systemImage: "square.and.arrow.up"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.orange)
                .disabled(diagnostics.isCreatingReport)

                createReportButton(EagleLocalization.text(
                    en: "Create New Diagnostic Report",
                    es: "Crear nuevo reporte de diagnóstico"
                ))
                .buttonStyle(.bordered)
            } else {
                createReportButton(EagleLocalization.text(
                    en: "Create Diagnostic Report",
                    es: "Crear reporte de diagnóstico"
                ))
                .buttonStyle(.borderedProminent)
            }

            if let error = diagnostics.reportError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        .padding(14)
        .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.22), lineWidth: 1)
        }
    }

    private func createReportButton(_ title: String) -> some View {
        Button {
            diagnostics.createReport()
        } label: {
            HStack {
                if diagnostics.isCreatingReport {
                    EagleRainbowSpinner(size: 18)
                }
                Text(title)
                    .frame(maxWidth: .infinity)
            }
        }
        .controlSize(.large)
        .tint(.orange)
        .disabled(diagnostics.isCreatingReport)
    }
}
