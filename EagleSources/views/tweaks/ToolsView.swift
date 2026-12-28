//
//  ToolsView.swift
//  Eagle
//
//  Created by ruter on 04.04.26.
//

import SwiftUI

struct procentry: Identifiable, Hashable {
    let id = UUID()
    let pid: Int32
    let name: String
}

struct ToolsView: View {
    @ObservedObject var access: EagleToolsAccess
    @State private var isaslr: Bool?
    @State var showtoken: Bool = false
    @AppStorage private var token: String
    @State private var issueclass: tokenclass = .rw
    @State private var issuepath: String = "/"
    @State private var uid: uid_t = getuid()
    @State private var pid: pid_t = getpid()
    @State private var status: String?
    @State private var crashname: String = "SpringBoard"

    init(access: EagleToolsAccess, defaults: UserDefaults = .standard) {
        self.access = access
        EagleUtilityPreferences.migrateIssuedToken(defaults: defaults)
        _token = AppStorage(
            wrappedValue: EagleUtilityPreferences.issuedToken(defaults: defaults),
            EagleUtilityPreferences.issuedTokenKey,
            store: defaults
        )
    }
    
    private enum tokenclass: String, CaseIterable, Identifiable {
        case read = "com.apple.app-sandbox.read"
        case write = "com.apple.app-sandbox.write"
        case rw = "com.apple.app-sandbox.read-write"

        var id: String { rawValue }

        var label: String {
            switch self {
            case .read: return "read"
            case .write: return "write"
            case .rw: return "read-write"
            }
        }
    }
    
    var body: some View {
        List {
            if !access.isEngineReady {
                Section {
                    Text("Kernel R/W is not ready. Run the exploit first.")
                        .foregroundColor(.secondary)
                } header: {
                    Text("Status")
                }
            }

            Section {
                HStack {
                    Text("ASLR:")
                    
                    Spacer()
                    
                    Text(isaslr.map { $0 ? "enabled" : "disabled" } ?? "unknown")
                        .foregroundColor(isaslr.map { $0 ? Color.red : Color.green } ?? .secondary)
                        .monospaced()
                    
                    Button {
                        refreshASLR()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(!access.isASLRAvailable)
                }
                
                Button {
                    if let state = access.requestASLRToggle() {
                        isaslr = state
                    } else {
                        isaslr = access.currentASLRState()
                        status = "ASLR change could not be verified. Check the current state before trying again."
                    }
                } label: {
                    Text("Toggle ASLR")
                }
                .disabled(!access.isASLRAvailable)
            } header: {
                Text("ASLR")
            } footer: {
                Text(access.isEngineReady && !access.isASLRAvailable
                     ? "ASLR is unavailable with this access engine."
                     : "Address Space Layout Randomization. Probably not useful for you.")
            }
            
            Section {
                Button("Respring") {
                    access.requestRespring()
                }
                
                HStack {
                    Text("ourproc: ")
                    Spacer()
                    Text(access.currentProcessAddress.map { String(format: "0x%llx", $0) } ?? "N/A")
                        .foregroundColor(.secondary)
                        .monospaced()
                }
                
                HStack {
                    Text("ourtask: ")
                    Spacer()
                    Text(access.currentTaskAddress.map { String(format: "0x%llx", $0) } ?? "N/A")
                        .foregroundColor(.secondary)
                        .monospaced()
                }
                
                HStack {
                    Text("UID:")

                    Spacer()

                    Text("\(uid)")
                        .font(.system(.body, design: .monospaced))
                        .foregroundColor(.secondary)

                    Button {
                        uid = getuid()
                        print(uid)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }

                HStack {
                    Text("PID:")
                    Spacer()

                    Text("\(pid)")
                        .font(.system(.body, design: .monospaced))
                        .foregroundColor(.secondary)

                    Button {
                        pid = getpid()
                        print(pid)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            } header: {
                Text("Process")
            }

            Section {
                HStack {
                    Text("Process: ")
                    Spacer()
                    TextField("e.g. SpringBoard", text: $crashname)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundColor(.secondary)
                        .monospaced()
                        .fixedSize(horizontal: true, vertical: false)
                }

                Button("Crash") {
                    if !access.requestProcessCrash(name: crashname) {
                        status = "The selected engine does not provide process crash, or the request failed."
                    }
                }
                .disabled(crashname.isEmpty || !access.isProcessCrashAvailable)
            } header: {
                Text("Crasher")
            } footer: {
                Text(access.isProcessCrashAvailable
                     ? "Crashes the selected process"
                     : "Process crash is unavailable with this access engine.")
            }

            Section {
                Button {
                    if access.preparePocketPosterHashes() {
                        status = "Succeeded. Open the Pocket Poster app, open settings and tap Detect."
                    } else {
                        status = "Failed. Check logs."
                    }
                } label: {
                    Text("Pocket Poster Helper")
                }
                .disabled(!access.isSandboxReady)
            } header: {
                Text("Pocket Poster")
            } footer: {
                Text("Get the needed hashes for Pocket Poster without the need of a PC.")
            }
            
            Section {
                HStack {
                    if showtoken {
                        Text(access.isSandboxReady ? "tkn" : "No Saved Token.")
                            .foregroundColor(.secondary)
                            .monospaced()
                    } else {
                        if !token.isEmpty {
                            Text(token)
                                .foregroundColor(.secondary)
                                .monospaced()
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } else {
                            Text("No Saved Token.")
                                .foregroundColor(.secondary)
                        }
                    }
                    
                    Spacer()
                    
                    Button {
                        UIPasteboard.general.string = token.isEmpty ? nil : token
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .disabled(token.isEmpty)
                }
                .contextMenu {
                    if !token.isEmpty {
                        Button {
                            UIPasteboard.general.string = token
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                    }
                }

                HStack {
                    Text("Class:")
                    Spacer()

                    Picker(" ", selection: $issueclass) {
                        ForEach(tokenclass.allCases) { tokenClass in
                            Text(tokenClass.label).tag(tokenClass)
                        }
                    }
                    .pickerStyle(.menu)
                }

                HStack {
                    Text("Path:")
                    Spacer()
                    
                    TextField("/", text: $issuepath)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundColor(.secondary)
                        .monospaced()
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Button {
                    token = access.issueToken(extensionClass: issueclass.rawValue, path: issuepath) ?? ""
                } label: {
                    Text("Issue Token")
                }
                .disabled(!access.isSandboxReady)
            } header: {
                Text("Sandbox")
            }
        }
        .navigationTitle("Tools")
        .eagleStatus($status, title: "Tools")
        .onAppear {
            if access.isASLRAvailable {
                refreshASLR()
            }
        }
        .onChange(of: access.isASLRAvailable) { available in
            if available { refreshASLR() }
            else { isaslr = nil }
        }
    }

    private func refreshASLR() {
        if let state = access.currentASLRState() {
            isaslr = state
        } else {
            isaslr = nil
            status = "ASLR state could not be verified."
        }
    }
}
