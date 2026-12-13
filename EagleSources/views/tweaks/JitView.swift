//
//  JitView.swift
//  Eagle
//
//  Created by ruter on 06.04.26.
//

import SwiftUI

struct proc: Identifiable {
    let id = UUID()
    let name: String
    let bundle: String
    let path: String
    let icon: UIImage?
}

struct JitView: View {
    @ObservedObject private var mgr = EagleAccessManager.shared
    @State private var query = ""
    @State private var allprocs: [proc] = []
    @State private var enablingbid: String? = nil
    @State private var processLoadGeneration = EagleJITDiscoveryGeneration()

    private var filteredprocs: [proc] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return allprocs }

        let q = trimmed.lowercased()
        return allprocs.filter { process in
            process.name.lowercased().contains(q) || process.bundle.lowercased().contains(q)
        }
    }
    
    var body: some View {
        NavigationStack {
            List {
                if !mgr.sbxready {
                    Section {
                        Text("Sandbox escape not ready. Run the sandbox escape first.")
                            .foregroundColor(.secondary)
                    } header: {
                        Text("Status")
                    }
                }

                HStack {
                    TextField("Search", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        loadprocs()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(!mgr.sbxready)
                }

                Section {
                    if filteredprocs.isEmpty {
                        Text(query.isEmpty ? "No apps found." : "No matches.")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(filteredprocs) { proc in
                            HStack {
                                if let icon = proc.icon {
                                    Image(uiImage: icon)
                                        .resizable()
                                        .frame(width: 40, height: 40)
                                        .clipShape(RoundedRectangle(cornerRadius: 9))
                                } else {
                                    Image("unknown")
                                        .resizable()
                                        .frame(width: 40, height: 40)
                                        .clipShape(RoundedRectangle(cornerRadius: 9))
                                }

                                VStack(alignment: .leading) {
                                    Text(proc.name)
                                        .font(.headline)
                                    Text(proc.bundle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                Button {
                                    enablejit(bundleID: proc.bundle)
                                } label: {
                                    if enablingbid == proc.bundle {
                                        ProgressView()
                                    } else {
                                        Text("Enable")
                                    }
                                }
                                .disabled(
                                    enablingbid != nil || !mgr.sbxready || !mgr.dsready ||
                                    mgr.rcrunning || mgr.rcSafetyLocked
                                )
                            }
                        }
                    }
                } footer: {
                    Text("Only works on apps with the `get-task-allow` entitlement.")
                }
            }
            .navigationTitle("EagleJIT")
        }
        .onAppear {
            if mgr.sbxready {
                loadprocs()
            } else {
                _ = processLoadGeneration.begin()
                allprocs.removeAll()
            }
        }
        .onChange(of: mgr.sbxready) { ready in
            if ready {
                loadprocs()
            } else {
                _ = processLoadGeneration.begin()
                allprocs.removeAll()
            }
        }
    }

    func loadprocs() {
        let generation = processLoadGeneration.begin()
        guard mgr.sbxready else {
            allprocs.removeAll()
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let apps = EagleJITAppDiscovery.scan().map { app in
                let icon = app.iconCandidatePaths.lazy.compactMap {
                    UIImage(contentsOfFile: $0)
                }.first
                return proc(
                    name: app.name, bundle: app.bundle, path: app.path,
                    icon: icon ?? UIImage(named: "unknown")
                )
            }

            DispatchQueue.main.async {
                guard processLoadGeneration.accepts(generation, sandboxReady: mgr.sbxready) else { return }
                allprocs = apps
            }
        }
    }

    private func enablejit(bundleID: String) {
        guard enablingbid == nil else { return }
        guard mgr.sbxready, mgr.dsready, !mgr.rcrunning, !mgr.rcSafetyLocked else {
            globallogger.log("(jit) preparation incomplete or remote session busy")
            return
        }

        enablingbid = bundleID
        globallogger.log("(jit) enabling for \(bundleID)...")

        // The ordinary setup path validates a reused session and serializes
        // repair. A running setup is never permission to use its native object.
        mgr.rcinit(process: "SpringBoard", migbypass: false) { success in
            guard success, self.mgr.rcready, !self.mgr.rcSafetyLocked,
                  let sbProc = self.mgr.sbProc else {
                globallogger.log("(jit) remote session unavailable: \(self.mgr.rcLastError ?? "unknown error")")
                self.enablingbid = nil
                return
            }

            let operationLabel = "jit:\(UUID().uuidString)"
            guard self.mgr.beginExclusiveRemoteCall(
                label: operationLabel, expectedSession: sbProc
            ) else {
                globallogger.log("(jit) remote session busy or invalid")
                self.enablingbid = nil
                return
            }

            DispatchQueue.global(qos: .userInitiated).async {
                let err: Int32 = bundleID.withCString { enable_jit(sbProc, $0) }
                let healthy = sbProc.isHealthy && !sbProc.lastCallTimedOut
                DispatchQueue.main.async {
                    if !healthy {
                        self.mgr.quarantineRemoteCall(reason: "JIT RemoteCall session failed verification")
                    }
                    self.mgr.endExclusiveRemoteCall(label: operationLabel)
                    if err == 0 && healthy {
                        globallogger.log("(jit) attach/detach completed for \(bundleID); verify JIT in the target app")
                    } else {
                        globallogger.log("(jit) error enabling for \(bundleID): \(err)")
                    }
                    self.enablingbid = nil
                }
            }
        }
    }
}
