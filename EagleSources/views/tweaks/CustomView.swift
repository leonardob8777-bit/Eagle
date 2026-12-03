//
//  CustomView.swift
//  Eagle
//
//  Created by ruter on 29.03.26.
//

import SwiftUI
import UniformTypeIdentifiers

struct CustomView: View {
    @ObservedObject var access: EagleCustomOverwriteAccess
    @State private var target: String = "/"
    @State private var showimport = false
    @State private var srcpath: String = ""
    @State private var srcname: String = "No file selected"
    @State private var isoverwriting = false
    @State private var sourceStore = EagleCustomOverwriteSourceStore()

    var body: some View {
        List {
            Section {
                TextField("/path/to/target", text: $target)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)

                HStack {
                    Text("Source")
                    Spacer()
                    Text(srcname)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Button("Choose Source File") {
                    showimport = true
                }
                .disabled(isoverwriting)

                Button(isoverwriting ? "Overwriting..." : "Overwrite Target") {
                    guard !isoverwriting else { return }
                    overwrite()
                }
                .disabled(!canoverwrite)
            } header: {
                Text("Custom Path Overwrite")
            } footer: {
                Text("Source must be a regular file; source and target must be readable and at most 8 MB. Eagle reads the target before writing, verifies the result and attempts to restore the previous bytes if verification fails. The interface may pause during this operation.")
            }

            Section {
                Text(globallogger.logs.last ?? "No logs yet")
                    .font(.system(size: 13, design: .monospaced))
            }
        }
        .navigationTitle("Custom Overwrite")
        .fileImporter(
            isPresented: $showimport,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                importsource(url)
            }
        }
        .onDisappear {
            sourceStore.close()
            srcpath = ""
            srcname = "No file selected"
        }
    }

    private var canoverwrite: Bool {
        access.isReady &&
            validatedTargetPath() != nil &&
            EagleCustomOverwriteFiles.sourceExists(atPath: srcpath) &&
            !isoverwriting
    }

    private func validatedTargetPath() -> String? {
        EagleCustomOverwriteFiles.validatedTargetPath(target)
    }

    private func importsource(_ url: URL) {
        do {
            let imported = try EagleCustomOverwriteFiles.importSource(url)
            sourceStore.adopt(URL(fileURLWithPath: imported.path))
            srcpath = imported.path
            srcname = imported.name
            access.record("selected source: \(srcname)")
        } catch {
            access.record("failed to import source: \(error.localizedDescription)")
        }
    }

    private func overwrite() {
        guard canoverwrite, let targetPath = validatedTargetPath(),
              let sourcePath = sourceStore.beginWrite() else { return }
        isoverwriting = true
        Task { @MainActor in
            await Task.yield()
            guard !sourceStore.isClosed else {
                sourceStore.finishWrite()
                isoverwriting = false
                return
            }
            let outcome = access.writeVerified(target: targetPath, source: sourcePath)
            sourceStore.finishWrite()
            isoverwriting = false
            switch outcome {
            case .applied:
                access.record("overwrite verified: \(targetPath)")
            case .alreadyDesired:
                access.record("target already has the selected bytes: \(targetPath)")
            case .unchanged:
                access.record("overwrite did not change target: \(targetPath)")
            case .recovered:
                access.record("overwrite failed; previous target bytes restored: \(targetPath)")
            case .recoveryUnverified:
                access.record("overwrite and recovery unverified; inspect target before retrying: \(targetPath)")
            case .rejected(let reason):
                access.record("overwrite rejected: \(reason) \(targetPath)")
            }
        }
    }
}
