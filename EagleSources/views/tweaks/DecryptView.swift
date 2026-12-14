//
//  DecryptView.swift
//  Eagle
//
//  Created by neonmodder123 on 23.05.26.
//

import SwiftUI

struct DecryptApp: Identifiable {
    let id = UUID()
    let name: String
    let bundleID: String
    let bundlePath: String
    let executable: String
    let icon: UIImage?
    var isEncrypted: DecryptStatus = .unknown
}

enum DecryptStatus {
    case encrypted, unencrypted, unknown
}

private enum DecryptExportError: LocalizedError {
    case invalidExecutable
    case mainBinary
    case framework(String)

    var errorDescription: String? {
        switch self {
        case .invalidExecutable: "App executable path is invalid."
        case .mainBinary: "Failed to decrypt the main binary."
        case .framework(let name): "Could not verify or decrypt framework \(name)."
        }
    }
}

struct DecryptView: View {
    @ObservedObject var access: EagleAppDecryptAccess
    @State private var query = ""
    @State private var apps: [DecryptApp] = []
    @State private var decryptingbid: String? = nil
    @State private var errormsg: String? = nil
    @State private var pendingdecrypt: DecryptApp? = nil
    @State private var resumeGate = EagleDecryptResumeGate()
    @State private var scanGeneration = UUID()
    @State private var appsLoading = false

    private var filteredapps: [DecryptApp] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return apps }
        let q = trimmed.lowercased()
        return apps.filter { $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !access.isSandboxReady {
                    Section {
                        Text("Sandbox escape not ready. Run the sandbox escape first.")
                            .foregroundColor(.secondary)
                    } header: { Text("Status") }
                }

                HStack {
                    TextField("Search", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(action: loadApps) {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(!access.isSandboxReady || decryptingbid != nil)
                }

                if let error = errormsg {
                    Section {
                        PlainAlert(title: "Error", icon: "exclamationmark.triangle", text: error, color: .red)
                    }
                }

                Section {
                    if filteredapps.isEmpty {
                        Text(query.isEmpty ? (appsLoading ? "Loading..." : "No apps found.") : "No matches.")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(filteredapps) { app in
                            AppRow(app: app, isdecrypting: decryptingbid == app.bundleID) {
                                startDecrypt(app)
                            }
                        }
                    }
                } header: {
                    HeaderLabel(text: "Installed Apps", icon: "app.badge")
                }
            }
            .navigationTitle("App Decrypt")
        }
        .onAppear {
            access.startLogging()
            if access.isSandboxReady { loadApps() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            DispatchQueue.main.async { self.resumePendingDecrypt() }
        }
        .onChange(of: access.isSandboxReady) { ready in
            if ready { loadApps() }
            else {
                scanGeneration = UUID()
                appsLoading = false
                apps.removeAll()
            }
        }
    }

    func loadApps() {
        guard access.isSandboxReady else { return }
        let generation = UUID()
        scanGeneration = generation
        appsLoading = true
        errormsg = nil
        DispatchQueue.global(qos: .userInitiated).async {
            var results: [DecryptApp] = []
            let bundleFolder = "/private/var/containers/Bundle/Application"

            guard let bundles = try? FileManager.default.contentsOfDirectory(atPath: bundleFolder) else {
                DispatchQueue.main.async {
                    guard scanGeneration == generation, access.isSandboxReady else { return }
                    appsLoading = false
                    apps.removeAll()
                    errormsg = "Could not read installed apps. Check sandbox access and retry."
                }
                return
            }

            for bundle in bundles {
                let appPath = bundleFolder + "/" + bundle
                guard let contents = try? FileManager.default.contentsOfDirectory(atPath: appPath) else { continue }
                for item in contents {
                    guard item.hasSuffix(".app") else { continue }
                    let fullAppPath = appPath + "/" + item
                    let infoPath = fullAppPath + "/Info.plist"
                    guard let info = NSDictionary(contentsOfFile: infoPath) else { continue }

                    let executable = info["CFBundleExecutable"] as? String ?? ""
                    if executable.isEmpty || executable == "." || executable == ".." ||
                       executable.contains("/") || executable.contains("\\") { continue }
                    let bundleid = info["CFBundleIdentifier"] as? String ?? ""
                    let name = (info["CFBundleDisplayName"] as? String) ??
                               (info["CFBundleName"] as? String) ??
                               (item as NSString).deletingPathExtension

                    var icon: UIImage? = nil
                    if let icons = info["CFBundleIcons"] as? [String: Any],
                       let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
                       let iconfiles = primary["CFBundleIconFiles"] as? [String],
                       let iconname = iconfiles.last {
                        let iconpath = fullAppPath + "/" + iconname
                        if let img = UIImage(contentsOfFile: iconpath) { icon = img }
                        else if let img = UIImage(contentsOfFile: iconpath + "@2x.png") { icon = img }
                        else if let img = UIImage(contentsOfFile: iconpath + ".png") { icon = img }
                    }

                    let encResult = access.encryption(of: fullAppPath, executable: executable)
                    let status: DecryptStatus
                    if encResult > 0 { status = .encrypted }
                    else if encResult == 0 { status = .unencrypted }
                    else { status = .unknown }

                    results.append(DecryptApp(
                        name: name, bundleID: bundleid, bundlePath: fullAppPath,
                        executable: executable,
                        icon: icon ?? UIImage(named: "unknown"),
                        isEncrypted: status
                    ))
                    break
                }
            }

            results.sort { $0.name.lowercased() < $1.name.lowercased() }
            DispatchQueue.main.async {
                guard scanGeneration == generation, access.isSandboxReady else { return }
                appsLoading = false
                apps = results
            }
        }
    }

    func startDecrypt(_ app: DecryptApp) {
        guard decryptingbid == nil && pendingdecrypt == nil else { return }
        guard access.isEngineReady else { errormsg = "Darksword not ready, run the exploit first."; return }
        guard access.isSandboxReady else { errormsg = "Sandbox not escaped."; return }

        let appurl = URL(fileURLWithPath: app.bundlePath)
        var total: Int64 = 0
        if let enumerator = FileManager.default.enumerator(at: appurl, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let furi as URL in enumerator {
                if let fs = (try? furi.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                    total += Int64(fs)
                }
            }
        }
        if total > 200 * 1024 * 1024 {
            Alertinator.shared.alert(
                title: "Large App",
                body: "This app is over 200 MB, decryption may take a while.",
                actionLabel: "Continue",
                action: { self.runDecrypt(app) }
            )
            return
        }
        runDecrypt(app)
    }

    func runDecrypt(_ app: DecryptApp) {
        guard decryptingbid == nil && pendingdecrypt == nil else { return }
        guard access.isEngineReady, access.isSandboxReady else {
            errormsg = "Preparation is no longer ready. Prepare Eagle and retry."
            return
        }
        errormsg = nil
        decryptingbid = app.bundleID

        let pid = access.pid(for: app.executable)
        if pid > 0 {
            doDecrypt(app, pid: pid)
        } else {
            pendingdecrypt = app
            let attempt = resumeGate.begin()

            var bgTask: UIBackgroundTaskIdentifier = .invalid
            bgTask = UIApplication.shared.beginBackgroundTask(withName: "AutoResumeDecrypt") {
                UIApplication.shared.endBackgroundTask(bgTask)
            }

            let ret = access.launch(app.bundleID)
            guard ret == 0 else {
                UIApplication.shared.endBackgroundTask(bgTask)
                pendingdecrypt = nil
                _ = resumeGate.consume(expected: attempt)
                decryptingbid = nil
                errormsg = "Could not launch app. Open it manually."
                return
            }

            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 2.5) {
                if let bundleIdentifier = Bundle.main.bundleIdentifier {
                    _ = access.launch(bundleIdentifier)
                }
                usleep(500000)

                DispatchQueue.main.async {
                    self.resumePendingDecrypt(expected: attempt, final: true)
                    UIApplication.shared.endBackgroundTask(bgTask)
                }
            }
        }
    }

    /// Called on the UI thread by either resumption path. The gate is consumed
    /// before starting the worker, so a second callback cannot start it again.
    func resumePendingDecrypt(expected: UUID? = nil, final: Bool = false) {
        guard let app = pendingdecrypt,
              let active = resumeGate.attempt,
              expected == nil || expected == active else { return }
        let pid = access.pid(for: app.executable)
        guard pid > 0 else {
            if final, resumeGate.consume(expected: active) {
                pendingdecrypt = nil
                decryptingbid = nil
                errormsg = "Process not found after launch. Try manually."
            }
            return
        }
        guard resumeGate.consume(expected: active) else { return }
        pendingdecrypt = nil
        doDecrypt(app, pid: pid)
    }

    func doDecrypt(_ app: DecryptApp, pid: pid_t) {
        let appName = (app.bundlePath as NSString).lastPathComponent
        let allowedName = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleanedName = app.name.components(separatedBy: allowedName.inverted).joined()
        let ipaBaseName = String((cleanedName.isEmpty ? "App" : cleanedName).prefix(80))
        guard let documentsURL = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask
        ).first else {
            decryptingbid = nil
            errormsg = "Could not locate Eagle's export directory."
            return
        }
        let applicationSupportURL = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first
        let temporaryURL = FileManager.default.temporaryDirectory
        let exportURL = documentsURL.appendingPathComponent("Decrypted", isDirectory: true)
        let exportDir = exportURL.path

        access.record("(decrypt) decrypting \(app.bundleID)...")

        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            var activeLocations: EagleDecryptTemporaryExport.Locations?
            defer {
                if let activeLocations {
                    try? fm.removeItem(at: activeLocations.workDirectory)
                    try? fm.removeItem(at: activeLocations.stagedIPA)
                }
            }
            do {
                guard !app.executable.isEmpty, app.executable != ".", app.executable != "..",
                      !app.executable.contains("/"), !app.executable.contains("\\") else {
                    throw DecryptExportError.invalidExecutable
                }
                try fm.createDirectory(atPath: exportDir, withIntermediateDirectories: true)
                let locations = try EagleDecryptTemporaryExport.prepareLocations(
                    documentsDirectory: documentsURL,
                    applicationSupportDirectory: applicationSupportURL,
                    temporaryDirectory: temporaryURL,
                    fileManager: fm
                )
                activeLocations = locations
                if locations.leaseActive {
                    let stagingDirectory = locations.stagingDirectory
                    DispatchQueue.global(qos: .utility).async {
                        EagleDecryptTemporaryExport.pruneDeadSessions(in: stagingDirectory)
                    }
                }
                let workDir = locations.workDirectory.path
                let destAppPath = workDir + "/" + appName
                let payloadDir = workDir + "/Payload"
                let payloadAppPath = payloadDir + "/" + appName
                let stagedIPA = locations.stagedIPA.path
                try fm.createDirectory(atPath: payloadDir, withIntermediateDirectories: true)
                try EagleDecryptBundleStaging.copyBundle(
                    from: URL(fileURLWithPath: app.bundlePath, isDirectory: true),
                    to: URL(fileURLWithPath: destAppPath, isDirectory: true), fileManager: fm
                )

                let mainBinary = destAppPath + "/" + app.executable
                guard access.decryptStagedBinary(at: mainBinary, pid: pid) == 0 else {
                    throw DecryptExportError.mainBinary
                }

                let srcFrameworks = app.bundlePath + "/Frameworks"
                var srcFwSt = stat()
                if stat(srcFrameworks, &srcFwSt) == 0 {
                    let frameworksPath = destAppPath + "/Frameworks"
                    let frameworks = try fm.contentsOfDirectory(atPath: frameworksPath)
                    for fw in frameworks where fw.hasSuffix(".framework") {
                        let fwName = (fw as NSString).deletingPathExtension
                        let fwPath = frameworksPath + "/" + fw
                        let plist = NSDictionary(contentsOfFile: fwPath + "/Info.plist")
                        let executable = plist?["CFBundleExecutable"] as? String ?? fwName
                        guard !executable.isEmpty, executable != ".", executable != "..",
                              !executable.contains("/"), !executable.contains("\\") else {
                            throw DecryptExportError.framework(fwName)
                        }
                        let fwBinary = fwPath + "/" + executable
                        guard fm.fileExists(atPath: fwBinary) else {
                            if plist?["CFBundleExecutable"] != nil { throw DecryptExportError.framework(fwName) }
                            continue
                        }
                        let status = access.encryption(of: fwBinary)
                        guard status >= 0 else { throw DecryptExportError.framework(fwName) }
                        if status > 0, access.decrypt(fwBinary, pid: pid, to: fwBinary) != 0 {
                            throw DecryptExportError.framework(fwName)
                        }
                    }
                }

                try fm.moveItem(atPath: destAppPath, toPath: payloadAppPath)
                try createZipArchive(
                    fromDirectory: URL(fileURLWithPath: workDir, isDirectory: true),
                    to: URL(fileURLWithPath: stagedIPA)
                )
                let ipaURL = try EagleDecryptTemporaryExport.publishIPA(
                    from: locations.stagedIPA,
                    documentsDirectory: documentsURL,
                    baseName: ipaBaseName
                )
                let ipaPath = ipaURL.path
                DispatchQueue.main.async {
                    decryptingbid = nil
                    access.record("(decrypt) ipa saved to \(ipaPath)")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        presentShareSheet(with: ipaURL)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    decryptingbid = nil
                    errormsg = "Export failed: \(error.localizedDescription)"
                    access.record("(decrypt) export failed: \(error.localizedDescription)")
                }
            }
        }
    }
}

struct AppRow: View {
    let app: DecryptApp
    let isdecrypting: Bool
    let ondecrypt: () -> Void

    var body: some View {
        HStack {
            if let icon = app.icon {
                Image(uiImage: icon)
                    .resizable().frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
            } else {
                Image("unknown")
                    .resizable().frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.headline)
                Text(app.bundleID).font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    switch app.isEncrypted {
                    case .encrypted:
                        Text("Encrypted").font(.caption2).foregroundStyle(.orange)
                    case .unencrypted:
                        Text("Unencrypted").font(.caption2).foregroundStyle(.green)
                    case .unknown:
                        Text("Not eligible").font(.caption2).foregroundStyle(.gray)
                    }
                }
            }

            Spacer()

            switch app.isEncrypted {
            case .encrypted:
                Button(action: ondecrypt) {
                    if isdecrypting { ProgressView() }
                    else { Text("Decrypt") }
                }
                .disabled(isdecrypting)
            case .unknown:
                Button(action: ondecrypt) {
                    if isdecrypting { ProgressView() }
                    else { Text("Decrypt") }
                }
                .disabled(true)
            case .unencrypted:
                Image(systemName: "checkmark.circle").foregroundColor(.green)
            }
        }
        .opacity(isdecrypting ? 0.6 : 1.0)
    }
}

