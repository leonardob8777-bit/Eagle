//
//  DirectoryView.swift
//  Eagle
//
//  Created by lunginspector on 5/22/26.
//

import SwiftUI
import Combine
import UniformTypeIdentifiers

struct santanderdirview: View {
    let item: santanderitem
    let readsbx: Bool
    let writevfs: Bool

    @EnvironmentObject private var nav: EagleFileNavigation
    @ObservedObject private var clip = EagleFileClipboard.shared
    @AppStorage("fmRecursiveSearch") private var recsearch = false

    @StateObject private var model: EagleDirectoryStore
    @State private var query = ""
    @State private var showimport = false
    @State private var msg: EagleFileMessage?
    @State private var infoitem: santanderitem?
    @State private var chmoditem: EagleDirectoryNativeRow?
    @State private var chownitem: EagleDirectoryNativeRow?
    @State private var delitem: santanderitem?
    @State private var renameitem: santanderitem?
    @State private var shownewfolder = false
    @State private var shownewfile = false
    @State private var showvfsinfo = false

    init(item: santanderitem, readsbx: Bool, writevfs: Bool) {
        self.item = item
        self.readsbx = readsbx
        self.writevfs = writevfs
        _model = StateObject(wrappedValue: EagleDirectoryStore(
            item: item, readsbx: readsbx, writevfs: writevfs,
            readDirectory: {
                EagleDirectoryListingSource.browser(item: $0, readsSandbox: $1, snapshot: $2)
            },
            readSnapshot: { EagleFileBrowserReadServices.snapshot() }
        ))
    }

    var body: some View {
        List {
            if model.loading && model.shownitems.isEmpty {
                Section {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                }
            } else if model.shownitems.isEmpty {
                Section {
                    Text(model.emptymsg ?? "Directory is empty.")
                        .foregroundColor(.secondary)
                }
            } else {
                Section {
                    ForEach(model.shownitems) { entry in
                        let nativeRow = model.displayedNativeRow(for: entry)
                        Button {
                            nav.stack.append(entry)
                        } label: {
                            row(entry: entry)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                copy(entry, nativeRow: nativeRow)
                            } label: {
                                Label("Copy", systemImage: "doc.on.doc")
                            }

                            Button {
                                infoitem = entry
                            } label: {
                                Label("Get Info", systemImage: "info.circle")
                            }

                            Button {
                                share(entry)
                            } label: {
                                Label("Share", systemImage: "square.and.arrow.up")
                            }

                            Button {
                                renameitem = entry
                            } label: {
                                Label("Rename", systemImage: "pencil")
                            }
                            .disabled(!readsbx)

                            Button {
                                replace(entry, nativeRow: nativeRow)
                            } label: {
                                Label("Replace With Clipboard", systemImage: "doc.on.clipboard")
                            }
                            .disabled(clip.item == nil || (!readsbx && !writevfs))

                            Button {
                                chmoditem = nativeRow
                            } label: {
                                Label("Chmod", systemImage: "lock.open")
                            }
                            .disabled(nativeRow == nil)

                            Button {
                                chownitem = nativeRow
                            } label: {
                                Label("Chown", systemImage: "person.crop.circle")
                            }
                            .disabled(nativeRow == nil)

                            Button(role: .destructive) {
                                delitem = entry
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                } footer: {
                    if !readsbx {
                        Text("This file manager is powered by vfs namecache lookups, not full directory enumeration. It may display inaccurate information.")
                    }
                }
            }
        }
        .navigationTitle(item.path == "/" ? "/" : item.name)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
        .onAppear {
            syncsettings()
            model.load()
        }
        .onDisappear { model.cancel() }
        .onChange(of: query) { newvalue in
            syncsettings()
            model.load(query: newvalue.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        .onChange(of: recsearch) { _ in
            syncsettings()
            model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        .refreshable {
            syncsettings()
            model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !readsbx {
                    Button {
                        showvfsinfo = true
                    } label: {
                        Image(systemName: "info.circle")
                    }
                }

                Menu {
                    Button {
                        if readsbx {
                            showimport = true
                        } else {
                            msg = EagleFileMessage(title: "Upload Unavailable", text: "Upload is only supported in SBX mode.")
                        }
                    } label: {
                        Label("Upload File", systemImage: "square.and.arrow.down")
                    }

                    Button {
                        if readsbx {
                            shownewfolder = true
                        } else {
                            msg = EagleFileMessage(title: "New Folder Unavailable", text: "Creating folders is only supported in SBX mode.")
                        }
                    } label: {
                        Label("New Folder", systemImage: "folder.badge.plus")
                    }

                    Button {
                        if readsbx {
                            shownewfile = true
                        } else {
                            msg = EagleFileMessage(title: "Create File Unavailable", text: "Creating files is only supported in SBX mode.")
                        }
                    } label: {
                        Label("Create File", systemImage: "doc.badge.plus")
                    }

                    Button {
                        paste(replace: false)
                    } label: {
                        Label("Paste", systemImage: "doc.on.clipboard")
                    }
                    .disabled(clip.item == nil || !readsbx)

                    Button {
                        paste(replace: true)
                    } label: {
                        Label("Paste (Replace)", systemImage: "doc.on.clipboard.fill")
                    }
                    .disabled(clip.item == nil || !readsbx)

                    Menu {
                        Button("Sort A-Z") {
                            model.sort = .az
                            model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
                        }
                        Button("Sort Z-A") {
                            model.sort = .za
                            model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
                        }
                    } label: {
                        Label("Sort", systemImage: "arrow.up.arrow.down")
                    }

                    Button {
                        model.showhidden.toggle()
                        model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
                    } label: {
                        Label(model.showhidden ? "Hide hidden files" : "Display hidden files", systemImage: "eye")
                    }

                    Button {
                        nav.go(santanderitem(path: "/", isdir: true))
                    } label: {
                        Label("Go to Root", systemImage: "externaldrive")
                    }

                    Button {
                        nav.go(santanderitem(path: NSHomeDirectory(), isdir: true))
                    } label: {
                        Label("Go to Home", systemImage: "house")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .fileImporter(isPresented: $showimport, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                upload(url)
            case .failure(let err):
                msg = EagleFileMessage(title: "Upload Failed", text: err.localizedDescription)
            }
        }
        .alert(item: $msg) { msg in
            Alert(title: Text(msg.title), message: Text(msg.text), dismissButton: .default(Text("OK")))
        }
        .alert("Delete", isPresented: Binding(get: { delitem != nil }, set: { if !$0 { delitem = nil } })) {
            Button("Cancel", role: .cancel) {
                delitem = nil
            }
            Button("Delete", role: .destructive) {
                if let entry = delitem {
                    delete(entry)
                }
                delitem = nil
            }
        } message: {
            Text("Delete \(delitem?.name ?? "item")?")
        }
        .sheet(item: $infoitem) { entry in
            infosheetcontent(entry: entry)
        }
        .sheet(item: $renameitem) { entry in
            santandernamesheet(
                title: "Rename",
                itemname: entry.name,
                placeholder: entry.name,
                actiontitle: "Rename"
            ) { newname in
                rename(entry, newname: newname)
            }
        }
        .sheet(item: $chmoditem) { selection in
            santanderchmodsheet(item: selection.item) { mode in
                let ok = model.withDisplayedAPFSPermission(for: selection) {
                    guard EagleFilePermissionsServices.live.isReadyForPermission() else { return false }
                    EagleLocalFileAttributes.clearImmutableIfPossible(atPath: selection.item.path)
                    return EagleFilePermissionsServices.live.changeMode(path: selection.item.path, mode: mode)
                }
                msg = EagleFileMessage(title: "Chmod", text: ok ? "Operation completed." : "Operation failed.")
                if !ok { model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }
        }
        .sheet(item: $chownitem) { selection in
            santanderchownsheet(item: selection.item) { uid, gid in
                let ok = model.withDisplayedAPFSPermission(for: selection) {
                    guard EagleFilePermissionsServices.live.isReadyForPermission() else { return false }
                    EagleLocalFileAttributes.clearImmutableIfPossible(atPath: selection.item.path)
                    return EagleFilePermissionsServices.live.changeOwner(path: selection.item.path, uid: uid, gid: gid)
                }
                msg = EagleFileMessage(title: "Chown", text: ok ? "Operation completed." : "Operation failed.")
                if !ok { model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }
        }
        .alert("File Manager Info", isPresented: $showvfsinfo) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("This browser is powered by vfs namecache lookups, not full directory enumeration. Some folders may appear empty unless entries are already cached. Symlinks may also be shown as files even when their targets are directories.")
        }
        .sheet(isPresented: $shownewfolder) {
            santandernamesheet(
                title: "New Folder",
                itemname: item.name,
                placeholder: "New Folder",
                actiontitle: "Create"
            ) { name in
                newfolder(name: name)
            }
        }
        .sheet(isPresented: $shownewfile) {
            santandernewfilesheet(itemname: item.name) { name, text in
                newfile(name: name, text: text)
            }
        }
    }

    private func syncsettings() {
        model.recsearch = recsearch
    }

    @ViewBuilder
    private func row(entry: santanderitem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: entry.icon)
                .foregroundColor(entry.isdir ? .accentColor : .secondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.display)
                    .foregroundColor(entry.name.hasPrefix(".") ? .gray : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                
                if entry.isApp {
                    Text(entry.appUDID)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(entry.path)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer()

            if entry.isdir {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(Color(uiColor: .tertiaryLabel))
            }
        }
        .contentShape(Rectangle())
    }

    private func copy(_ entry: santanderitem, nativeRow: EagleDirectoryNativeRow?) {
        let source: EagleFileClipboardSource
        if readsbx {
            source = .sandbox
        } else {
            guard let nativeRow, nativeRow.item == entry,
                  let reservation = model.vfsSourceReservation(for: nativeRow) else {
                msg = EagleFileMessage(title: "Copy Failed", text: "VFS session changed. Reload and copy again.")
                model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
                return
            }
            source = .vfs(reservation: reservation)
        }
        clip.set(item: EagleFileClipboardItem(path: entry.path, isdir: entry.isdir, name: entry.name),
                 source: source)
        msg = EagleFileMessage(title: "Copied", text: entry.name)
    }

    private func rename(_ entry: santanderitem, newname: String) {
        guard readsbx else {
            msg = EagleFileMessage(title: "Rename Unavailable", text: "Rename is only supported in SBX mode.")
            return
        }

        do {
            let renamed = try EagleLocalFileChanges.rename(item: entry, to: newname) { path in
                EagleLocalFileAttributes.clearImmutableIfPossible(atPath: path)
            }
            guard renamed else { return }
            model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            msg = EagleFileMessage(title: "Rename Failed", text: error.localizedDescription)
        }
    }

    private func newfolder(name: String) {
        guard readsbx else {
            msg = EagleFileMessage(title: "New Folder Unavailable", text: "Creating folders is only supported in SBX mode.")
            return
        }

        do {
            try EagleLocalFileChanges.createFolder(name: name, in: item.path)
            model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            msg = EagleFileMessage(title: "New Folder Failed", text: error.localizedDescription)
        }
    }

    private func newfile(name: String, text: String) {
        guard readsbx else {
            msg = EagleFileMessage(title: "Create File Unavailable", text: "Creating files is only supported in SBX mode.")
            return
        }

        do {
            try EagleLocalFileChanges.createFile(name: name, in: item.path, text: text)
            model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            msg = EagleFileMessage(title: "Create File Failed", text: error.localizedDescription)
        }
    }

    private func paste(replace: Bool) {
        guard readsbx else {
            msg = EagleFileMessage(title: "Paste Unavailable", text: "Paste is only supported in SBX mode.")
            return
        }
        guard let copied = clip.selection else { return }
        let clipitem = copied.item

        do {
            let copiedResult: Result<Void, Error> = copied.source.withCurrentSession(
                failure: .failure(EagleFileClipboardSourceFailure.sessionChanged)
            ) {
                Result {
                    let dest = try EagleFilePaths.pastePath(item: clipitem, in: item.path, replacing: replace)
                    try EagleLocalFileCopy.copy(
                        from: URL(fileURLWithPath: clipitem.path), to: URL(fileURLWithPath: dest),
                        replacing: replace
                    ) { destination in
                        EagleLocalFileAttributes.clearImmutableIfPossible(atPath: destination.path)
                    }
                }
            }
            try copiedResult.get()
            model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            msg = EagleFileMessage(title: "Paste Failed", text: error.localizedDescription)
        }
    }

    private func replace(_ entry: santanderitem, nativeRow: EagleDirectoryNativeRow?) {
        guard let copied = clip.selection else { return }
        let clipitem = copied.item

        if writevfs && !entry.isdir && !clipitem.isdir {
            var sourceChanged = false
            let ok = nativeRow.map { row in
                guard row.item == entry else { return false }
                return model.withDisplayedVFSWrite(for: row) {
                    sourceChanged = true
                    return copied.source.withCurrentSession(failure: false) {
                        sourceChanged = false
                        return EagleFileManagerAccess.live.overwrite(at: row.item.path, from: clipitem.path)
                    }
                }
            } ?? false
            if ok {
                model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
            } else {
                msg = EagleFileMessage(
                    title: "Replace Failed",
                    text: sourceChanged ? EagleFileClipboardSourceFailure.sessionChanged.localizedDescription
                                        : "VFS overwrite failed."
                )
                model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return
        }

        guard readsbx else {
            msg = EagleFileMessage(title: "Replace Unavailable", text: "Replace is only supported in SBX mode.")
            return
        }

        do {
            let copiedResult: Result<Void, Error> = copied.source.withCurrentSession(
                failure: .failure(EagleFileClipboardSourceFailure.sessionChanged)
            ) {
                Result {
                    let dest = try EagleFilePaths.replacementPath(item: clipitem, at: entry.path)
                    try EagleLocalFileCopy.copy(
                        from: URL(fileURLWithPath: clipitem.path), to: URL(fileURLWithPath: dest),
                        replacing: true
                    ) { destination in
                        EagleLocalFileAttributes.clearImmutableIfPossible(atPath: destination.path)
                    }
                }
            }
            try copiedResult.get()
            model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            msg = EagleFileMessage(title: "Replace Failed", text: error.localizedDescription)
        }
    }

    private func delete(_ entry: santanderitem) {
        guard readsbx else {
            msg = EagleFileMessage(title: "Delete Unavailable", text: "Delete is only supported in SBX mode.")
            return
        }

        do {
            try EagleLocalFileChanges.remove(at: entry.path)
            model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            msg = EagleFileMessage(title: "Delete Failed", text: error.localizedDescription)
        }
    }

    @MainActor
    private func share(_ entry: santanderitem) {
        guard readsbx else {
            msg = EagleFileMessage(title: "Share Unavailable", text: "Share is only supported in SBX mode.")
            return
        }
        guard !entry.isdir else {
            msg = EagleFileMessage(title: "Share Unavailable", text: "Sharing folders is not supported.")
            return
        }
        guard FileManager.default.isReadableFile(atPath: entry.path) else {
            msg = EagleFileMessage(title: "Share Failed", text: "File is not readable.")
            return
        }

        presentShareSheet(with: URL(fileURLWithPath: entry.path))
    }

    private func upload(_ url: URL) {
        guard readsbx else {
            msg = EagleFileMessage(title: "Upload Unavailable", text: "Upload is only supported in SBX mode.")
            return
        }
        guard url.startAccessingSecurityScopedResource() else {
            msg = EagleFileMessage(title: "Upload Failed", text: "Unable to access selected file.")
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }

        let base = (item.path as NSString).appendingPathComponent(url.lastPathComponent)
        let dest = EagleFilePaths.availableCopyPath(base: base)

        do {
            try EagleLocalFileCopy.copy(from: url, to: URL(fileURLWithPath: dest))
            model.load(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            msg = EagleFileMessage(title: "Upload Failed", text: error.localizedDescription)
        }
    }
}
