//
//  WhitelistView.swift
//  Eagle
//
//  Created by ruter on 29.03.26.
//

import SwiftUI

struct WhitelistView: View {
    @ObservedObject var access: EagleWhitelistAccess

    private let files = EagleWhitelistDocument.targets()

    @State private var contents: [String: String] = [:]
    @State private var status: String?
    @State private var patching = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        loadall()
                    } label: {
                        if patching {
                            HStack {
                                ProgressView()
                                Text("Working...")
                            }
                        } else {
                            Text("Refresh")
                        }
                    }
                    .disabled(!access.isSandboxReady || patching)

                    Button("Patch (Empty Plist)") {
                        patchall()
                    }
                    .disabled(!access.isSandboxReady || patching)
                } header: {
                    Text("Actions")
                } footer: {
                    Text("Overwrites MobileIdentityData blacklist files with an empty plist.")
                }

                ForEach(files) { f in
                    Section {
                        ScrollView {
                            Text(contents[f.path] ?? "(not loaded)")
                                .font(.system(size: 13, design: .monospaced))
                                .textSelection(.enabled)
                        }
                        .frame(minHeight: 120)
                    } header: {
                        Text(f.name)
                    } footer: {
                        Text(f.path)
                    }
                }
            }
            .navigationTitle("Whitelist")
            .eagleStatus($status, title: "Whitelist")
            .onAppear {
                if access.isSandboxReady {
                    loadall()
                }
            }
        }
    }

    private func loadall() {
        guard access.isSandboxReady else {
            status = "sandbox escape not ready"
            return
        }
        patching = true
        defer { patching = false }
        var next: [String: String] = [:]
        for f in files {
            guard let data = EagleWhitelistDocument.read(path: f.path, maxSize: 2 * 1024 * 1024) else {
                next[f.path] = "(failed to read)"
                continue
            }
            next[f.path] = EagleWhitelistDocument.render(data: data)
        }
        contents = next
    }

    private func patchall() {
        guard access.isSandboxReady else {
            status = "sandbox escape not ready"
            return
        }
        patching = true
        defer { patching = false }

        let result = EagleWhitelistPatch.apply(targets: files) { path, data in
            EagleWhitelistWriter.write(path: path, data: data, access: access)
        }
        switch result {
        case .failedToBuildPlist:
            status = "failed to build empty plist"
            return
        case .completed(let failures):
            if failures.isEmpty {
                status = "Patched all files!"
            } else {
                status = "Failed to patch: \(failures.joined(separator: ", "))"
            }
        }
        loadall()
    }
}
