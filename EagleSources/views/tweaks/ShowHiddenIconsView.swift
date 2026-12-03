//
//  ShowHiddenIconsView.swift
//  Eagle
//

import SwiftUI

struct ShowHiddenIconsView: View {
    @ObservedObject var access: EagleHiddenIconsAccess

    @State private var isEnabled = false
    @State private var hasLoadedPreference = false
    @State private var isLoading = false
    @State private var status: String?
    @State private var confirmRebuildDB = false

    var body: some View {
        List {
            Section(
                header: HeaderLabel(text: "Home Screen", icon: "app.badge"),
                footer: Text("Writes SBIconVisibility to GlobalPreferences. Reboot to check the effect. Application State DB rebuild is currently unavailable.")
            ) {
                Toggle("Show Hidden Icons", isOn: Binding(
                    get: { isEnabled },
                    set: { setEnabled($0) }
                ))
                .disabled(isLoading || !canWrite || !hasLoadedPreference)

                HStack {
                    Text("Preference")
                    Spacer()
                    Text(hasLoadedPreference ? (isEnabled ? "Enabled" : "Disabled") : "Unknown")
                        .foregroundColor(hasLoadedPreference && isEnabled ? .green : .secondary)
                        .monospaced()
                }
            }

            Section(
                header: HeaderLabel(text: "Actions", icon: "wrench.and.screwdriver"),
                footer: Text("Refresh only reloads the current SBIconVisibility value from GlobalPreferences. It does not rebuild SpringBoard caches.")
            ) {
                Button {
                    loadState()
                } label: {
                    if isLoading {
                        HStack {
                            Text("Refreshing...")
                            Spacer()
                            ProgressView()
                        }
                    } else {
                        Text("Refresh Preference State")
                    }
                }
                .disabled(isLoading || !canWrite)

                HStack {
                    Button(role: .destructive) {
                        reset()
                    } label: {
                        Text("Remove Preference")
                    }
                    .disabled(isLoading || !canWrite || !hasLoadedPreference)

                    Spacer()

                    Button {
                        Alertinator.shared.alert(
                            title: "Remove Preference",
                            body: "Deletes the SBIconVisibility key from GlobalPreferences instead of writing false. This restores the default preference value. Reboot to check the effect; Application State DB rebuild is currently unavailable."
                        )
                    } label: {
                        Image(systemName: "info.circle")
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.plain)
                }

                HStack {
                    Button(role: .destructive) {
                        confirmRebuildDB = true
                    } label: {
                        Text("Rebuild Application State DB")
                    }
                    .disabled(isLoading || !canWrite || !access.canSafelyRebuildApplicationStateDatabase)

                    Spacer()

                    Button {
                        Alertinator.shared.alert(
                            title: "Rebuild Application State DB",
                            body: "Unavailable until Eagle can stop database activity, preserve all original files, verify the rebuild and restore them safely after a failure. Show Hidden Icons and Remove Preference remain available."
                        )
                    } label: {
                        Image(systemName: "info.circle")
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.plain)
                }
                Text("Database rebuild is unavailable until its backup and restore path are verified.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Show Hidden Icons")
        .onAppear {
            loadState()
        }
        .eagleStatus($status, title: "Show Hidden Icons")
        .alert("Rebuild Application State DB?", isPresented: $confirmRebuildDB) {
            Button("Cancel", role: .cancel) {}
            Button("Rebuild", role: .destructive) {
                rebuildApplicationStateDB()
            }
        } message: {
            Text("Database rebuild is unavailable until Eagle can preserve and restore every database file safely while SpringBoard is active. No database file will be changed.")
        }
    }

    private var canWrite: Bool {
        access.isReady
    }

    private func loadState() {
        guard canWrite else {
            hasLoadedPreference = false
            status = "Sandbox escape or VFS is not ready."
            return
        }

        isLoading = true
        defer { isLoading = false }

        let result = access.getVisibilityPreference()
        if result.ok {
            isEnabled = result.value as? Bool ?? false
            hasLoadedPreference = true
        } else {
            hasLoadedPreference = false
            status = result.message
        }
    }

    private func setEnabled(_ enabled: Bool) {
        guard canWrite else {
            status = "Sandbox escape or VFS is not ready."
            return
        }

        isLoading = true
        defer { isLoading = false }

        let result = access.setVisibilityPreference(enabled)

        if result.ok {
            isEnabled = enabled
            status = enabled
                ? "SBIconVisibility enabled. Reboot to check the effect. Database rebuild is currently unavailable."
                : "SBIconVisibility preference removed. Reboot to check the effect. Database rebuild is currently unavailable."
        } else {
            status = result.message
            loadState()
        }
    }

    private func reset() {
        setEnabled(false)
    }

    private func rebuildApplicationStateDB() {
        guard access.canSafelyRebuildApplicationStateDatabase else {
            status = "Database rebuild is unavailable until its backup and restore path are verified. No database file was changed."
            return
        }
        guard canWrite else {
            status = "Sandbox escape or VFS is not ready."
            return
        }

        isLoading = true
        defer { isLoading = false }

        var failures: [String] = []
        for (dbPath, result) in access.clearApplicationStateDatabase() {
            if !result.ok {
                failures.append("\(dbPath): \(result.message)")
            }
        }

        if failures.isEmpty {
            status = "Application State DB cleared. Reboot the device now. Do not rely on respring; it may leave SpringBoard on a black screen. Some widget configuration may be lost."
        } else {
            status = failures.joined(separator: "\n")
        }
    }
}

#Preview {
    NavigationStack {
        ShowHiddenIconsView(access: .legacy(manager: EagleAccessManager.shared))
    }
}
