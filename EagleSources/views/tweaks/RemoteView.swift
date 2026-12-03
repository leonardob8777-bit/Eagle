//
//  RemoteView.swift
//  Eagle
//
//  Created by ruter on 17.04.26.
//

import SwiftUI
import Darwin

struct RemoteView: View {
    @ObservedObject var mgr: EagleAccessManager
    private let applicationEffects = EagleRemoteApplicationEffects()
    private let remoteFactory = EagleRemoteCallFactory()
    private let marketplaceEffects = EagleRemoteMarketplaceEffects()
    private let springBoardEffects = EagleRemoteSpringBoardEffects()
    @State private var statusBarTimeFormat: String = "HH:mm"
    @State private var running: Bool = false
    @State private var columns: Int = 5
    @State private var performanceHUD: Int = -1
    @AppStorage("rcdockunlimited") private var rcdockunlimited: Bool = false
    @State private var customProcessName: String = "SpringBoard"
    @State private var customFunctionName: String = "getpid"
    @State private var customArgsText: String = ""
    @State private var customTimeoutMs: Int = 100
    @State private var customMigBypass: Bool = false
    @State private var customLastResult: String = ""
    @State private var hsRows: Int = 6
    @State private var hsColumns: Int = 4
    @State private var freakyrunning: Bool = false
    @State private var freakyseq: Int = 0

    private var dockMaxColumns: Int { rcdockunlimited ? 50 : 10 }

    var body: some View {
        List {
            Section {
                TextField("Date format (e.g. HH:mm)", text: $statusBarTimeFormat)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)

                Button {
                    let format = statusBarTimeFormat
                    run("Status Bar Time Format") { process in
                        springBoardEffects.setStatusBarTimeFormat(
                            session: process,
                            format: format
                        )
                        return "status_bar_time_format() done"
                    }
                } label: {
                    Text("Apply")
                }
            } header: {
                Text("Status Bar Time Format")
            } footer: {
                Text("The text automatically updates every MINUTE")
            }

            Section {
                Button {
                    run("Hide Icon Labels") { process in
                        let hidden = springBoardEffects.hideIconLabels(session: process)
                        return "hide_icon_labels() -> \(hidden)"
                    }
                } label: {
                    Text("Hide Icon Labels")
                }
            } header: {
                Text("SpringBoard")
            }

            Section {
                Stepper(value: $hsColumns, in: 1...10) {
                    HStack {
                        Text("Home screen columns")
                        Spacer()
                        Text("\(hsColumns)")
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                }
                
                Stepper(value: $hsRows, in: 1...10) {
                    HStack {
                        Text("Home screen rows")
                        Spacer()
                        Text("\(hsRows)")
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                }

                Button {
                    let columns = hsColumns
                    let rows = hsRows
                    run("Patch Home Screen Grid \(columns)x\(rows)") { process in
                        return springBoardEffects.patchHomeScreenGrid(
                            session: process,
                            columns: Int32(columns),
                            rows: Int32(rows)
                        )
                            ? "patch_homescreen_grid(\(columns), \(rows)) -> ok"
                            : "patch_homescreen_grid(\(columns), \(rows)) -> failed"
                    }
                } label: {
                    Text("Apply Home Screen Grid")
                }
            }

            Section {
                Stepper(value: $columns, in: 1...dockMaxColumns) {
                    HStack {
                        Text("Dock columns")
                        Spacer()
                        Text("\(columns)")
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                }
                .onChange(of: rcdockunlimited) { _ in
                    if !rcdockunlimited, columns > 10 {
                        columns = 10
                    }
                }

                Button {
                    let selectedColumns = columns
                    run("Apply Dock Columns=\(selectedColumns)") { process in
                        let result = springBoardEffects.setDockIconCount(
                            session: process,
                            count: Int32(selectedColumns)
                        )
                        return result == 0
                            ? "set_dock_icon_count(\(selectedColumns)) -> ok"
                            : "set_dock_icon_count(\(selectedColumns)) -> failed (\(result))"
                    }
                } label: {
                    Text("Apply Dock Columns")
                }
            }

            Section {
                Button {
                    run("Enable Upside Down") { process in
                        let result = springBoardEffects.enableUpsideDown(session: process)
                        return result == 0
                            ? "enable_upside_down() -> ok"
                            : "enable_upside_down() -> failed (\(result))"
                    }
                } label: {
                    Text("Enable Upside Down")
                }
            }

            Section {
                Button {
                    run("Enable Floating Dock") { process in
                        let result = springBoardEffects.enableFloatingDock(session: process)
                        return result == 0
                            ? "enable_floating_dock() -> ok"
                            : "enable_floating_dock() -> failed (\(result))"
                    }
                } label: {
                    Text("Enable Floating Dock")
                }
                
                Button {
                    run("Enable Grid App Switcher") { process in
                        let result = springBoardEffects.enableGridAppSwitcher(session: process)
                        return result == 0
                            ? "enable_grid_app_switcher() -> ok"
                            : "enable_grid_app_switcher() -> failed (\(result))"
                    }
                } label: {
                    Text("Enable Grid App Switcher (Broken animation)")
                }
                
                Button {
                    run("Enable UIKit Debug Overlay") { process in
                        let result = springBoardEffects.enableDebugOverlay(session: process)
                        return result == 0
                            ? "enable_debug_overlay() -> ok"
                            : "enable_debug_overlay() -> failed (\(result))"
                    }
                } label: {
                    Text("Enable UIKit Debug Overlay")
                }

                /*
                Button {
                    togglefreakydog()
                } label: {
                    Text(freakyrunning ? "Stop Freaky Dog Overlay" : "Start Freaky Dog Overlay")
                }
                */
            } footer: {
                Text("To use UIKit Debug Overlay, double tap the status bar.")
            }
            
            Section {
                Picker("Performance HUD", selection: $performanceHUD) {
                    Text("Off").tag(-1)
                    Text("Basic").tag(0)
                    Text("Backdrops").tag(1)
                    Text("Particles").tag(2)
                    Text("Full").tag(3)
                    Text("Power").tag(5)
                    Text("EDR").tag(7)
                    Text("Glitches").tag(8)
                    Text("GPU Time").tag(9)
                    Text("Memory Bandwidth").tag(10)
                }
                Button("Apply Performance HUD") {
                    let selection = performanceHUD
                    run("Performance HUD") { process in
                        _ = springBoardEffects.setPerformanceHUD(
                            session: process,
                            selection: Int32(selection)
                        )
                        guard process.isHealthy, !process.lastCallTimedOut else {
                            return "set_performance_hud(\(selection)) -> failed: remote session unhealthy"
                        }
                        let observed = springBoardEffects.performanceHUD(session: process)
                        return observed == Int32(selection)
                            ? "set_performance_hud(\(selection)) -> readback matched"
                            : "set_performance_hud(\(selection)) -> failed readback (\(observed))"
                    }
                }
                Button("Refresh Current HUD") {
                    refreshPerformanceHUD()
                }
                .onAppear {
                    refreshPerformanceHUD()
                }
            } footer: {
                Text("These call into SpringBoard via RemoteCall. Keep RemoteCall initialized while running them.")
                
                if !mgr.rcready {
                    Text("RemoteCall is not initialized. How are you here?")
                }
            }
            .disabled(!mgr.rcready || running || mgr.rcrunning || mgr.rcSafetyLocked)
            
            if #available(iOS 17.4, *) {
                Section {
                    Button {
                        mgr.rcinitDaemon(serviceName: "com.apple.xpc.amsaccountsd", process: "amsaccountsd", migbypass: false) { proc in
                            guard let proc else {
                                DispatchQueue.main.async { mgr.logmsg("rc init failed") }
                                return
                            }
                            let succeeded = marketplaceEffects.overwriteEligibility(session: proc) == 0
                            let healthy = proc.isHealthy && !proc.lastCallTimedOut
                            let cleanupResult = healthy ? remoteFactory.destroy(proc) : -1
                            DispatchQueue.main.async {
                                if cleanupResult != 0 {
                                    mgr.retainFailedDetachedRemoteCall(
                                        proc, reason: "Marketplace eligibility session cleanup failed"
                                    )
                                }
                                mgr.eligibilitystate = succeeded && cleanupResult == 0
                                mgr.logmsg("overwrite_eligibility() returned: \(succeeded && cleanupResult == 0 ? "success" : "failure")")
                                if cleanupResult != 0 {
                                    Alertinator.shared.notice(
                                        title: "Marketplace Session Failed",
                                        body: "Close and reopen Eagle before another RemoteCall operation.",
                                        succeeded: false
                                    )
                                }
                            }
                        }
                    } label: {
                        HStack {
                            Text("Overwrite eligibility (one time setup)")
                            if let state = mgr.eligibilitystate {
                                Spacer()
                                if state {
                                    Image(systemName: "checkmark.circle")
                                        .foregroundColor(.green)
                                } else {
                                    Image(systemName: "xmark.circle")
                                        .foregroundColor(.red)
                                }
                            }
                        }
                    }
                    .disabled(mgr.eligibilitystate ?? false)
                    
                    Button {
                        mgr.eu1progress = 0.0
                        mgr.eu2progress = 0.0
                        mgr.eu1running = true
                        mgr.eu2running = true
                        mgr.rcinitDaemon(serviceName: "com.apple.managedappdistributiond.xpc", process: "managedappdistributiond", migbypass: false) { proc in
                            guard let proc else {
                                DispatchQueue.main.async {
                                    mgr.logmsg("rc init failed")
                                    mgr.eu1running = false
                                }
                                return
                            }
                            marketplaceEffects.overrideCountryCode(session: proc) { progress in
                                DispatchQueue.main.async {
                                    self.mgr.eu1progress = progress
                                }
                            }
                            let healthy = proc.isHealthy && !proc.lastCallTimedOut
                            let cleanupResult = healthy ? remoteFactory.destroy(proc) : -1
                            DispatchQueue.main.async {
                                if cleanupResult != 0 {
                                    mgr.retainFailedDetachedRemoteCall(
                                        proc, reason: "Managed App Distribution session cleanup failed"
                                    )
                                    mgr.eu1progress = 0
                                    Alertinator.shared.notice(
                                        title: "Marketplace Session Failed",
                                        body: "Close and reopen Eagle before another RemoteCall operation.",
                                        succeeded: false
                                    )
                                }
                                mgr.eu1running = false
                            }
                        }
                        // fix unable to load app info
                        mgr.rcinitDaemon(serviceName: "com.apple.appstorecomponentsd.xpc", process: "appstorecomponentsd", migbypass: false) { proc in
                            guard let proc else {
                                DispatchQueue.main.async {
                                    mgr.logmsg("rc init failed")
                                    mgr.eu2running = false
                                }
                                return
                            }
                            marketplaceEffects.overrideCountryCode(session: proc) { progress in
                                DispatchQueue.main.async {
                                    self.mgr.eu2progress = progress
                                }
                            }
                            let healthy = proc.isHealthy && !proc.lastCallTimedOut
                            let cleanupResult = healthy ? remoteFactory.destroy(proc) : -1
                            DispatchQueue.main.async {
                                if cleanupResult != 0 {
                                    mgr.retainFailedDetachedRemoteCall(
                                        proc, reason: "App Store Components session cleanup failed"
                                    )
                                    mgr.eu2progress = 0
                                    Alertinator.shared.notice(
                                        title: "Marketplace Session Failed",
                                        body: "Close and reopen Eagle before another RemoteCall operation.",
                                        succeeded: false
                                    )
                                }
                                mgr.eu2running = false
                            }
                        }
                    } label: {
                        HStack {
                            if mgr.eu1running || mgr.eu2running {
                                ProgressView(value: (mgr.eu1progress + mgr.eu2progress)/2)
                                    .progressViewStyle(.circular)
                                    .frame(width: 18, height: 18)
                                Text("Running...")
                                Spacer()
                                Text("\(Int((mgr.eu1progress + mgr.eu2progress)/2 * 100))%")
                            } else {
                                Text("Enable Spoof EU Region")
                                Spacer()
                                if mgr.eu1progress + mgr.eu2progress == 2 {
                                    Image(systemName: "checkmark.circle")
                                        .foregroundColor(.green)
                                } else if mgr.dsattempted && mgr.dsfailed {
                                    Image(systemName: "xmark.circle")
                                        .foregroundColor(.red)
                                }
                            }
                        }
                    }
                    .disabled(mgr.eu1running || mgr.eu2running || mgr.eu1progress+mgr.eu2progress == 2)
                } footer: {
                    Text("Enables installing of EU/Japan Marketplace apps.")
                }
                .disabled(isdebugged() || mgr.rcrunning || !mgr.rcready)
            }
            
            Section {
                Button {
                    let manager = mgr
                    run("YouTube Tweaks") { _ in
                        guard let proc = remoteFactory.make(process: "youtube", migbypass: false) else {
                            return "youtube: failed to initialize remote session"
                        }
                        guard proc.isHealthy, !proc.lastCallTimedOut, proc.pid > 0 else {
                            DispatchQueue.main.async {
                                manager.retainFailedDetachedRemoteCall(
                                    proc, reason: "YouTube remote session failed validation"
                                )
                            }
                            return "youtube: remote session is invalid; close and reopen Eagle"
                        }
                        applicationEffects.applyYouTubeTweaks(session: proc)
                        let healthy = proc.isHealthy && !proc.lastCallTimedOut
                        let cleanupResult = healthy ? remoteFactory.destroy(proc) : -1
                        if cleanupResult != 0 {
                            DispatchQueue.main.async {
                                manager.retainFailedDetachedRemoteCall(
                                    proc, reason: "YouTube remote session cleanup failed"
                                )
                            }
                            return "youtube: session timed out or cleanup failed; close and reopen Eagle"
                        }
                        return "youtube: request sent; verify the effect in the app"
                    }
                } label: {
                    Text("Generic Youtube Tweaks")
                }
            }
            .disabled(!mgr.rcready || running || mgr.rcrunning || mgr.rcSafetyLocked)
            
            Section {
                Button {
                    _ = mgr.rccall(name: "exit", args: [0], timeout: 100)
                } label: {
                    Text("Respring")
                }
            } header: {
                Text("Tools")
            }
            .disabled(!mgr.rcready || running || mgr.rcrunning || mgr.rcSafetyLocked)
            
            Section {
                TextField("Process name", text: $customProcessName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                HStack {
                    TextField("Function (symbol or 0xaddr)", text: $customFunctionName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(1)
                    
                    TextEditor(text: $customArgsText)
                        .font(.system(.body, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Stepper(value: $customTimeoutMs, in: 10...5000, step: 10) {
                    HStack {
                        Text("Timeout")
                        Spacer()
                        Text("\(customTimeoutMs) ms")
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                }

                Toggle("MIG filter bypass", isOn: $customMigBypass)

                Button {
                    let processName = customProcessName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let function = customFunctionName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let (args, parseError) = parseRemoteCallArgs(customArgsText)
                    let migBypass = customMigBypass
                    let timeoutMs = customTimeoutMs
                    let manager = mgr
                    run("Custom RemoteCall \(processName):\(function)") { _ in
                        guard !processName.isEmpty else { return "custom: missing process name" }
                        guard !function.isEmpty else { return "custom: missing function name" }

                        if let parseError {
                            return "custom: args parse error: \(parseError)"
                        }

                        guard let target = remoteFactory.resolve(nameOrAddress: function) else {
                            return "custom: failed to resolve \(function)"
                        }

                        guard let proc = remoteFactory.make(process: processName, migbypass: migBypass) else {
                            return "custom: RemoteCall init failed for \(processName)"
                        }

                        let ret = remoteFactory.call(
                            session: proc,
                            target: target,
                            args: args,
                            timeout: Int32(timeoutMs)
                        )

                        let err = proc.lastError ?? ""
                        let suffix = err.isEmpty ? "" : " (err: \(err))"
                        let healthy = proc.isHealthy && !proc.lastCallTimedOut
                        let cleanupResult = healthy ? remoteFactory.destroy(proc) : -1
                        if cleanupResult != 0 {
                            // The queued closure retains proc until the session store
                            // takes ownership. A timed-out call is never destroyed here.
                            DispatchQueue.main.async {
                                manager.retainFailedDetachedRemoteCall(
                                    proc, reason: "Custom RemoteCall session cleanup failed"
                                )
                            }
                            return "custom: session timed out or cleanup failed; close and reopen Eagle"
                        }
                        return "custom: \(processName) \(function)(\(args.count) args) -> 0x\(String(ret, radix: 16)) / \(ret)\(suffix)"
                    } onComplete: { msg in
                        self.customLastResult = msg
                    }
                } label: {
                    Text("Call")
                }

                if !customLastResult.isEmpty {
                    Text(customLastResult)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundColor(.secondary)
                        .textSelection(.enabled)
                }
            } header: {
                Text("Custom RemoteCall")
            } footer: {
                Text("Resolves a symbol or an absolute address. Numeric args are passed as x0-x7 then stack.")
            }
            .disabled(!mgr.rcready || running || mgr.rcrunning || mgr.rcSafetyLocked)

            Section {
                HStack(alignment: .top) {
                    AsyncImage(url: URL(string: "https://github.com/khanhduytran0.png")) { image in
                        image
                            .resizable()
                            .scaledToFill()
                    } placeholder: {
                        ProgressView()
                    }
                    .frame(width: 40, height: 40)
                    .clipShape(Circle())
                    
                    VStack(alignment: .leading) {
                        Text("Duy Tran")
                            .font(.headline)
                        
                        Text("Responsible for most things related to remotecall.")
                            .font(.subheadline)
                            .foregroundColor(Color.secondary)
                    }
                    
                    Spacer()
                }
                .onTapGesture {
                    if let url = URL(string: "https://github.com/khanhduytran0"),
                       UIApplication.shared.canOpenURL(url) {
                        UIApplication.shared.open(url)
                    }
                }
                
                HStack(alignment: .top) {
                    AsyncImage(url: URL(string: "https://github.com/zeroxjf.png")) { image in
                        image
                            .resizable()
                            .scaledToFill()
                    } placeholder: {
                        ProgressView()
                    }
                    .frame(width: 40, height: 40)
                    .clipShape(Circle())
                    
                    VStack(alignment: .leading) {
                        Text("0xjf")
                            .font(.headline)
                        
                        Text("Powercuff and SBCustomizer")
                            .font(.subheadline)
                            .foregroundColor(Color.secondary)
                    }
                    
                    Spacer()
                }
                .onTapGesture {
                    if let url = URL(string: "https://github.com/zeroxjf"),
                       UIApplication.shared.canOpenURL(url) {
                        UIApplication.shared.open(url)
                    }
                }
                
                HStack(alignment: .top) {
                    AsyncImage(url: URL(string: "https://github.com/Scr-eam.png")) { image in
                        image
                            .resizable()
                            .scaledToFill()
                    } placeholder: {
                        ProgressView()
                    }
                    .frame(width: 40, height: 40)
                    .clipShape(Circle())
                    
                    VStack(alignment: .leading) {
                        Text("Scream")
                            .font(.headline)
                        
                        Text("Fixed Hide Icon Labels")
                            .font(.subheadline)
                            .foregroundColor(Color.secondary)
                    }
                    
                    Spacer()
                }
                .onTapGesture {
                    if let url = URL(string: "https://github.com/Scr-eam"),
                       UIApplication.shared.canOpenURL(url) {
                        UIApplication.shared.open(url)
                    }
                }
            } header: {
                Text("Credits")
            }
        }
        .navigationTitle("RemoteCall")
        .onDisappear {
            if freakyrunning, let proc = mgr.sbProc {
                stopfreakydog(proc)
            }
        }
    }

    private func run(
        _ name: String,
        _ work: @escaping (RemoteCall) -> String,
        onComplete: ((String) -> Void)? = nil
    ) {
        guard mgr.rcready, !running, !mgr.rcrunning, !mgr.rcSafetyLocked,
              let process = mgr.sbProc else { return }
        let operationLabel = "RemoteView:\(UUID().uuidString)"
        guard mgr.beginExclusiveRemoteCall(
            label: operationLabel, expectedSession: process
        ) else {
            mgr.logmsg("(rc) \(name) rejected: remote session busy or invalid")
            return
        }
        running = true
        mgr.logmsg("(rc) \(name)...")

        DispatchQueue.global(qos: .userInitiated).async {
            let result = work(process)
            let healthy = process.isHealthy && !process.lastCallTimedOut
            DispatchQueue.main.async {
                if !healthy {
                    self.mgr.quarantineRemoteCall(reason: "RemoteView \(name) session failed verification")
                }
                self.mgr.endExclusiveRemoteCall(label: operationLabel)
                self.mgr.logmsg("(rc) \(result)")
                onComplete?(result)
                if !healthy || self.isRemoteCallFailure(result) {
                    let message = healthy ? result : "RemoteCall session failed verification. Close and reopen Eagle before another operation."
                    Alertinator.shared.notice(title: "\(name) Failed", body: message, succeeded: false)
                }
                self.running = false
            }
        }
    }

    private func refreshPerformanceHUD() {
        run("Read Performance HUD") { process in
            String(springBoardEffects.performanceHUD(session: process))
        } onComplete: { value in
            if let selection = Int(value),
               [-1, 0, 1, 2, 3, 5, 7, 8, 9, 10].contains(selection) {
                performanceHUD = selection
            }
        }
    }

    private func isRemoteCallFailure(_ result: String) -> Bool {
        let lowercased = result.lowercased()
        return lowercased.contains("-> -1") ||
            lowercased.contains("failed") ||
            lowercased.contains("timed out") ||
            lowercased.contains("invalid")
    }

    private func togglefreakydog() {
        guard mgr.rcready, let proc = mgr.sbProc else { return }

        if freakyrunning {
            stopfreakydog(proc)
            return
        }

        let view = springBoardEffects.enableFreakyDogOverlay(session: proc)
        guard view != 0 else {
            mgr.logmsg("(rc) enable_freaky_dog_overlay() failed")
            return
        }

        let seq = freakyseq + 1
        freakyseq = seq
        freakyrunning = true
        mgr.logmsg("(rc) enable_freaky_dog_overlay() -> 0x\(String(view, radix: 16))")

        let screen = UIScreen.main.bounds
        let maxw = max(Int(screen.width), 200)
        let maxh = max(Int(screen.height), 300)

        DispatchQueue.global(qos: .userInitiated).async {
            while true {
                let shouldcontinue = DispatchQueue.main.sync { () -> Bool in
                    self.freakyrunning && self.freakyseq == seq && self.mgr.rcready && self.mgr.sbProc != nil
                }
                if !shouldcontinue {
                    break
                }

                let size = Int.random(in: 110...220)
                let x = Int.random(in: 0...max(maxw - size, 0))
                let y = Int.random(in: 40...max(maxh - size, 40))
                let result = springBoardEffects.moveFreakyDogOverlay(
                    session: proc,
                    view: view,
                    x: Int32(x),
                    y: Int32(y),
                    width: Int32(size),
                    height: Int32(size)
                )
                if result != 0 {
                    DispatchQueue.main.async {
                        self.mgr.logmsg("(rc) move_freaky_dog_overlay() failed: \(result)")
                        self.stopfreakydog(proc)
                    }
                    break
                }

                usleep(UInt32.random(in: 25000...90000))
            }
        }
    }

    private func stopfreakydog(_ proc: RemoteCall) {
        freakyrunning = false
        freakyseq += 1
        let result = springBoardEffects.disableFreakyDogOverlay(session: proc)
        mgr.logmsg("(rc) disable_freaky_dog_overlay() -> \(result)")
    }

    private func parseRemoteCallArgs(_ text: String) -> (args: [UInt64], error: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ([], nil) }

        let separators = CharacterSet(charactersIn: ", \t\r\n")
        let tokens = trimmed
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var out: [UInt64] = []
        out.reserveCapacity(tokens.count)

        for token in tokens {
            if let value = parseUInt64OrInt64BitPattern(token) {
                out.append(value)
            } else {
                return ([], "bad token '\(token)'")
            }
        }

        return (out, nil)
    }

    private func parseUInt64OrInt64BitPattern(_ token: String) -> UInt64? {
        if token.hasPrefix("-") {
            let rest = String(token.dropFirst())
            if rest.lowercased().hasPrefix("0x") {
                let hex = String(rest.dropFirst(2))
                guard let magnitude = UInt64(hex, radix: 16) else { return nil }
                let signed = -Int64(bitPattern: magnitude)
                return UInt64(bitPattern: signed)
            } else {
                guard let signed = Int64(rest) else { return nil }
                return UInt64(bitPattern: -signed)
            }
        }

        if token.lowercased().hasPrefix("0x") {
            return UInt64(token.dropFirst(2), radix: 16)
        }

        return UInt64(token)
    }

}
