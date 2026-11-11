//
//  WhitelistView.swift
//  lara
//
//  Created by ruter on 29.03.26.
//

import SwiftUI
import Darwin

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

        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: [:],
            format: .xml,
            options: 0
        ) else {
            status = "failed to build empty plist"
            return
        }

        var failures: [String] = []

        for f in files {
            let result = sbxwrite(path: f.path, data: data)
            if !result.hasPrefix("ok") {
                failures.append("\(f.name): \(result)")
            }
        }

        if failures.isEmpty {
            status = "Patched all files!"
        } else {
            status = "Failed to patch: \(failures.joined(separator: ", "))"
        }

        loadall()
    }

    private func sbxwrite(path: String, data: Data) -> String {
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        if fd == -1 {
            return vfsfallback(path: path, data: data, reason: "open failed: errno=\(errno) \(String(cString: strerror(errno)))")
        }
        defer { close(fd) }

        var total = 0
        let wroteAll = data.withUnsafeBytes { ptr -> Bool in
            guard let base = ptr.baseAddress else { return data.isEmpty }
            while total < ptr.count {
                let n = write(fd, base.advanced(by: total), ptr.count - total)
                if n <= 0 { return false }
                total += n
            }
            return true
        }

        if !wroteAll {
            return vfsfallback(path: path, data: data, reason: "write failed: errno=\(errno) \(String(cString: strerror(errno)))")
        }

        return "ok (\(total) bytes)"
    }

    private func vfsfallback(path: String, data: Data, reason: String) -> String {
        guard access.isVFSReady else {
            return reason + " | vfs not ready"
        }
        let ok = access.overwriteWithVFS(path: path, data: data)
        return ok ? "ok (vfs overwrite)" : reason + " | vfs overwrite failed"
    }
}
