//
//  FileView.swift
//  Eagle
//
//  Created by lunginspector on 5/22/26.
//

import SwiftUI
import _AVKit_SwiftUI

struct santanderfileview: View {
    let item: santanderitem
    let readsbx: Bool
    let writevfs: Bool

    @State private var preview: EagleFilePreview = .loading
    @State private var resources = EagleFilePreviewResources()
    @StateObject private var mediaPlayback = EagleVideoPreviewPlayback()
    @State private var editor = EagleFileEditor()
    @State private var query = ""
    @State private var msg: EagleFileMessage?
    @State private var exporturl: URL?
    @State private var showexport = false
    @State private var readTicket: EagleFileBrowserReadTicket?
    @State private var loadedSnapshot: EagleFileBrowserReadSnapshot?

    var body: some View {
        Group {
            switch preview {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

            case let .text(value, canedit):
                if editor.isEditing && canedit {
                    TextEditor(text: $editor.text)
                        .font(.system(.body, design: .monospaced))
                        .padding(.horizontal, 4)
                } else {
                    ScrollView {
                        Text(highlighted(text: value, query: query))
                            .font(.system(.body, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                            .textSelection(.enabled)
                    }
                }

            case let .image(img):
                GeometryReader { geo in
                    ScrollView([.horizontal, .vertical]) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                    }
                }

            case let .media(url):
                EagleFileVideoPreview(url: url, playback: mediaPlayback).id(url)

            case let .error(err):
                ScrollView {
                    Text(err)
                        .font(.system(.body, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle(item.name)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
        .onAppear {
            load()
        }
        .onDisappear {
            cleanup()
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if caneditfile {
                    Button(editor.isEditing ? "Save" : "Edit") {
                        if editor.isEditing {
                            save()
                        } else {
                            startedit()
                        }
                    }
                }

                if exporturl != nil {
                    Button {
                        showexport = true
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
        }
        .alert(item: $msg) { msg in
            Alert(title: Text(msg.title), message: Text(msg.text), dismissButton: .default(Text("OK")))
        }
        .fileExporter(
            isPresented: $showexport,
            document: EagleFileDocument(url: exporturl ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("empty")),
            contentType: item.type ?? .data,
            defaultFilename: item.name
        ) { result in
            if case .failure(let err) = result {
                msg = EagleFileMessage(title: "Export Failed", text: err.localizedDescription)
            }
        }
    }

    private var caneditfile: Bool {
        switch preview {
        case let .text(_, canedit):
            return canedit && (readsbx || writevfs)
        default:
            return false
        }
    }

    private func load() {
        // A refreshed preview may replace and delete its prior temporary URL.
        mediaPlayback.disappear()
        readTicket?.cancel()
        loadedSnapshot = nil
        let ticket = EagleFileBrowserReadTicket()
        readTicket = ticket
        let resources = resources
        let request = resources.begin()
        preview = .loading
        let item = item
        let readsbx = readsbx
        let snapshot = EagleFileBrowserReadServices.snapshot()

        EagleFileBrowserReadWorker.queue.async {
            guard !ticket.isCancelled else { return }
            let access = EagleFileBrowserContentAccess.make(snapshot: snapshot, ticket: ticket)
            let loaded = access.load(item: item, readsSandbox: readsbx)
            let outurl: URL?
            if case let .media(url) = loaded.preview {
                outurl = url
            } else {
                outurl = ticket.isCancelled ? nil : access.prepareTemporary(
                    item: item, readsSandbox: readsbx, maximumSize: 128 * 1024 * 1024
                )
            }

            DispatchQueue.main.async {
                var createdFiles: [URL] = []
                if !readsbx {
                    if let outurl { createdFiles.append(outurl) }
                    if case let .media(url) = loaded.preview { createdFiles.append(url) }
                }
                guard resources.accept(request, createdFiles: createdFiles) else { return }
                // Hybrid mode reads from sandbox but writes through VFS, so
                // its preview must belong to the session that Save can use.
                if (!readsbx || writevfs) &&
                    !snapshot.withCurrentNativeSession(failure: false, operation: { true }) {
                    _ = resources.accept(request, createdFiles: [])
                    loadedSnapshot = nil
                    editor.receive(text: "", editable: false)
                    exporturl = nil
                    preview = .error("VFS session changed. Reopen this file after Prepare.")
                    return
                }
                loadedSnapshot = snapshot
                preview = loaded.preview
                editor.receive(text: loaded.text, editable: loaded.editable)
                exporturl = outurl
            }
        }
    }

    private func startedit() {
        guard editor.beginEditing() else {
            msg = EagleFileMessage(title: "Edit Unavailable", text: "This file type isn't editable in the viewer.")
            return
        }
    }

    private func save() {
        var sessionChanged = false
        let result = editor.save(path: item.path) { data in
            let write = {
                EagleFileContentServices.live.write(
                    path: self.item.path, data: data,
                    readsSandbox: self.readsbx, writesVFS: self.writevfs
                )
            }
            guard writevfs else { return write() }
            sessionChanged = true
            guard let loadedSnapshot else { return false }
            return loadedSnapshot.withCurrentNativeSession(failure: false) {
                sessionChanged = false
                return write()
            }
        }
        switch result {
        case .saved:
            msg = EagleFileMessage(title: "Saved", text: "File updated.")
            load()
        case .invalidPropertyList:
            msg = EagleFileMessage(title: "Save Failed", text: "Invalid plist format.")
        case .writeFailed:
            if sessionChanged {
                msg = EagleFileMessage(title: "Save Failed", text: "VFS session changed. Reloading the file.")
                load()
            } else {
                msg = EagleFileMessage(title: "Save Failed", text: writevfs ? "VFS overwrite failed." : "Unable to write file.")
            }
        case .editUnavailable:
            msg = EagleFileMessage(title: "Edit Unavailable", text: "This file type isn't editable in the viewer.")
        }
    }

    private func highlighted(text: String, query: String) -> AttributedString {
        var out = AttributedString(text)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return out }

        var scan = text.startIndex..<text.endIndex
        while let found = text.range(of: q, options: [.caseInsensitive], range: scan, locale: .current) {
            if let lower = AttributedString.Index(found.lowerBound, within: out),
               let upper = AttributedString.Index(found.upperBound, within: out) {
                out[lower..<upper].backgroundColor = .yellow.opacity(0.35)
            }

            if found.upperBound == text.endIndex {
                break
            }
            scan = found.upperBound..<text.endIndex
        }
        return out
    }

    private func cleanup() {
        readTicket?.cancel()
        readTicket = nil
        mediaPlayback.disappear()
        resources.close()
    }
}
