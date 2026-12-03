//
//  VarCleanView.swift
//  Eagle
//
//  credits to: m1337v
//

import SwiftUI

struct VarCleanView: View {
    @ObservedObject var access: EagleVarCleanAccess
    @State private var groups: [EagleVarCleanGroup] = []
    @State private var isrefreshing = false
    @State private var isdeleting = false
    @State private var statusmsg: String?
    @State private var showdeleteconfirm = false

    private var cleanupok: Bool { access.canDelete }

    private var selectedcount: Int {
        groups.reduce(0) { count, group in
            count + group.items.filter { $0.isselected && EagleVarCleanDeletion.mayRemoveSelectedPath($0.path) }.count
        }
    }

    var body: some View {
        List {
            Section("Status") {
                Text(cleanupok
                     ? "Cleanup enabled via sandbox escape."
                     : "Detection only. Escape the sandbox to delete matched paths.")
                    .foregroundColor(.secondary)
                Text("Deletion has no in-app restore. Direct children of /var are protected.")
                    .font(.footnote)
                    .foregroundColor(.secondary)

                if let statusmsg, !statusmsg.isEmpty {
                    Text(statusmsg)
                        .foregroundColor(.secondary)
                        .font(.footnote)
                }
            }

            if groups.isEmpty && !isrefreshing {
                Section("Matches") {
                    Text("No blacklisted residue from VarCleanRules.json was found.")
                        .foregroundColor(.secondary)
                }
            } else {
                ForEach(groups.indices, id: \.self) { groupidx in
                    Section(groups[groupidx].path) {
                        ForEach(groups[groupidx].items.indices, id: \.self) { itemidx in
                            let item = groups[groupidx].items[itemidx]
                            let mayRemove = EagleVarCleanDeletion.mayRemoveSelectedPath(item.path)
                            Button {
                                guard cleanupok, mayRemove else { return }
                                groups[groupidx].items[itemidx].isselected.toggle()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: item.issymlink ? "link" : (item.isdir ? "folder" : "doc"))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 22)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name)
                                            .foregroundColor(.primary)
                                        Text(item.path)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                            .lineLimit(2)
                                    }
                                    Spacer()
                                    if !mayRemove {
                                        Text("Protected")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    } else if cleanupok {
                                        Image(systemName: item.isselected ? "checkmark.circle.fill" : "circle")
                                            .foregroundColor(item.isselected ? .red : .secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(!cleanupok || !mayRemove)
                        }
                    }
                }
            }
        }
        .navigationTitle("VarClean")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Task { await refresh() }
                } label: {
                    if isrefreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(isrefreshing || isdeleting)

                Button(selectedcount == 0 ? "Select All" : "Clear") {
                    toggleselection()
                }
                .disabled(!cleanupok || groups.isEmpty || isdeleting)

                Button("Clean") {
                    showdeleteconfirm = true
                }
                .disabled(!cleanupok || selectedcount == 0 || isdeleting)
            }
        }
        .task {
            await refresh()
        }
        .alert("Delete Selected Items?", isPresented: $showdeleteconfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                Task { await deleteselected() }
            }
        } message: {
            Text("Delete \(selectedcount) matched path\(selectedcount == 1 ? "" : "s")? Eagle cannot restore deleted files.")
        }
    }

    private func toggleselection() {
        let shouldselect = selectedcount == 0
        for groupidx in groups.indices {
            for itemidx in groups[groupidx].items.indices {
                groups[groupidx].items[itemidx].isselected = shouldselect &&
                    EagleVarCleanDeletion.mayRemoveSelectedPath(groups[groupidx].items[itemidx].path)
            }
        }
    }

    @MainActor
    private func refresh() async {
        guard !isrefreshing else { return }
        isrefreshing = true
        defer { isrefreshing = false }

        let newgroups = await Task.detached(priority: .userInitiated) {
            EagleVarCleanDiscovery.loadGroups()
        }.value

        groups = newgroups
        if groups.isEmpty {
            statusmsg = nil
        } else {
            let matchcount = groups.reduce(0) { $0 + $1.items.count }
            statusmsg = "Found \(matchcount) matched path\(matchcount == 1 ? "" : "s")."
        }
    }

    @MainActor
    private func deleteselected() async {
        guard cleanupok else { return }
        isdeleting = true
        defer { isdeleting = false }

        let selectedpaths = groups
            .flatMap(\.items)
            .filter(\.isselected)
            .map(\.path)
        let result = EagleVarCleanDeletion.delete(selectedPaths: selectedpaths)
        let deletedcount = result.deletedCount
        let failures = result.failures

        if failures.isEmpty {
            statusmsg = "Deleted \(deletedcount) path\(deletedcount == 1 ? "" : "s")."
        } else {
            statusmsg = "Deleted \(deletedcount) path\(deletedcount == 1 ? "" : "s"), failed \(failures.count): \(failures.prefix(2).joined(separator: "; "))"
        }

        await refresh()
    }
}
