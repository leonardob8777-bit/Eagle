//
//  ContentView.swift
//
//  Created by ruter on 23.03.26.
//

import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var mgr: EagleAccessManager
    @ObservedObject private var logger = globallogger
    @AppStorage(EaglePreferenceKeys.accessMethod) private var selectedmethod: method = .hybrid
    @AppStorage("logsdisplaymode") private var selectedlogsdisplaymode: logsdisplaymode = .toolbar
    @AppStorage(EaglePreferenceKeys.disableLogDividers) private var loggernobs: Bool = true
    
    @State private var showSettings: Bool = false
    @State private var dlingkcache: Bool = false
    
    init() {
        globallogger.capture()
    }
    
    var body: some View {
        NavigationStack {
            List {
                AlertsSection
                KRWSection
                RCSection
                ActionsSection
                DebugSection
                InlineLogsSection
            }
            .navigationTitle("Eagle Custom")
            .toolbar {
                if selectedlogsdisplaymode == .toolbar {
                    Button(action: {
                        mgr.showLogs.toggle()
                    }) {
                        Image(systemName: "terminal")
                    }
                }
                Button(action: {
                    showSettings.toggle()
                }) {
                    Image(systemName: "gear")
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
        }
    }
    
    private var AlertsSection: some View {
        Section {
            if !mgr.hasOffsets {
                if mgr.usesEngineCompatibility {
                    PlainAlert(title: "Compatibility not verified", icon: "exclamationmark.triangle.fill", text: "Complete Prepare to verify the selected engine's compatibility data.")
                } else {
                    PlainAlert(title: "No offsets found!", icon: "exclamationmark.triangle.fill", text: "Kernelcache offsets are missing. Click \"Run Exploit\" and then fetch the offsets.")
                }
            }
        }
    }
    
    private var KRWSection: some View {
        Section {
            LabeledContent(content: {
                if mgr.dsready {
                    Image(systemName: "checkmark.circle")
                } else if mgr.dsrunning {
                    HStack {
                        Text("\(Int(mgr.dsprogress * 100))%")
                        ProgressView()
                    }
                } else if mgr.dsattempted && mgr.dsfailed {
                    Image(systemName: "xmark.circle")
                }
            }) {
                Button("Run Exploit", action: {
                    guard !isunsupported(), !isdebugged() else { return }
                    var returned = false
                    var rejectedBeforeReturn = false
                    let cacheReserved = mgr.run { success in
                        if !returned && !success { rejectedBeforeReturn = true }
                    }
                    returned = true
                    if !cacheReserved {
                        Alertinator.shared.alert(
                            title: EagleLocalization.text(en: "Prepare", es: "Preparar"),
                            body: EagleLocalization.text(
                                en: "Eagle is busy with another operation. Try again when it finishes.",
                                es: "Eagle está ocupado con otra operación. Reinténtalo cuando termine."
                            )
                        )
                    } else if rejectedBeforeReturn {
                        Alertinator.shared.alert(
                            title: EagleLocalization.text(en: "Prepare", es: "Preparar"),
                            body: EagleLocalization.text(
                                en: "The device could not be prepared. You can try again.",
                                es: "No se pudo preparar el dispositivo. Puedes intentarlo de nuevo."
                            )
                        )
                    }
                })
                .disabled(
                    mgr.dsready || mgr.dsrunning || isdebugged() || isunsupported()
                )
            }
            
            if !mgr.hasOffsets && mgr.usesEngineCompatibility {
                Button("Verify Compatibility") {
                    guard !dlingkcache else { return }
                    dlingkcache = true
                    mgr.resolveEngineCompatibility { verified in
                        dlingkcache = false
                        if !verified { mgr.logmsg("Selected engine compatibility verification failed") }
                    }
                }
                .disabled(dlingkcache || !mgr.dsready)
            } else if !mgr.hasOffsets {
                Button {
                    guard !dlingkcache else { return }
                    dlingkcache = true
                    let cacheCapture = mgr.kernelCacheCapture

                    DispatchQueue.global(qos: .userInitiated).async {
                        guard let cacheReservation = EagleKernelCacheOperation.tryBegin() else {
                            DispatchQueue.main.async {
                                dlingkcache = false
                                mgr.logmsg("Kernelcache fetch deferred: another operation is running")
                                Alertinator.shared.alert(
                                    title: EagleLocalization.text(en: "Kernelcache busy", es: "Kernelcache ocupado"),
                                    body: EagleLocalization.text(
                                        en: "Eagle is busy with another operation. Try again when it finishes.",
                                        es: "Eagle está ocupado con otra operación. Reinténtalo cuando termine."
                                    )
                                )
                            }
                            return
                        }
                        let outcome = fetchkcache(capture: cacheCapture, reservation: cacheReservation,
                                                  validatePublished: { dlkcache() })
                        DispatchQueue.main.async {
                            mgr.hasOffsets = outcome == .loaded
                            if outcome == .recoveryRequired {
                                mgr.logmsg("Kernelcache capture requires recovery; previous backup was retained")
                                Alertinator.shared.alert(
                                    title: EagleLocalization.text(en: "Kernelcache recovery needed", es: "Se requiere recuperar el kernelcache"),
                                    body: EagleLocalization.text(
                                        en: "Eagle could not verify the captured cache. If present, the recovery copy is in Eagle's Documents as kernelcache.eagle-previous. Automatic fetch pauses while it remains. Keep it and contact support before retrying.",
                                        es: "Eagle no pudo verificar el caché capturado. Si existe, la copia está en Documentos de Eagle como kernelcache.eagle-previous. La captura automática se pausa mientras esté allí. Consérvala y contacta con soporte antes de reintentar."
                                    )
                                )
                            }
                            dlingkcache = false
                            EagleKernelCacheOperation.finish(cacheReservation)
                        }
                    }
                } label: {
                    if dlingkcache {
                        HStack {
                            Text("Fetching Kernelcache...")
                            Spacer()
                            ProgressView()
                        }
                    } else {
                        Text("Fetch Kernelcache")
                    }
                }
                .disabled(dlingkcache || !mgr.dsready)
            } else {
                if selectedmethod == .hybrid {
                    LabeledContent(content: {
                        if mgr.vfsready && mgr.sbxready {
                            Image(systemName: "checkmark.circle")
                        } else if mgr.vfsrunning || mgr.sbxrunning {
                            HStack {
                                Text("Running...")
                                ProgressView()
                            }
                        } else if (mgr.vfsattempted && mgr.vfsfailed) || (mgr.sbxattempted && mgr.sbxfailed) {
                            Image(systemName: "xmark.circle")
                        }
                    }) {
                        Button("Initialize System", action: initializeHybridSystem)
                        .disabled(!mgr.hasOffsets || !mgr.dsready || mgr.vfsrunning || mgr.sbxrunning || (mgr.vfsready && mgr.sbxready) || isdebugged())
                    }
                }
                
                // initalize vfs
                if selectedmethod == .vfs {
                    LabeledContent(content: {
                        if mgr.vfsready {
                            Image(systemName: "checkmark.circle")
                        } else if mgr.vfsrunning {
                            HStack {
                                Text("\(Int(mgr.dsprogress * 100))%")
                                ProgressView()
                            }
                        } else if mgr.vfsattempted && mgr.vfsfailed {
                            Image(systemName: "xmark.circle")
                        }
                    }) {
                        Button("Initialize VFS", action: {
                            mgr.vfsinit()
                        })
                        .disabled(!mgr.dsready || mgr.vfsready || mgr.vfsrunning || isdebugged())
                    }
                }
                
                // escape sandbox
                if selectedmethod == .sbx {
                    LabeledContent(content: {
                        if mgr.sbxready {
                            Image(systemName: "checkmark.circle")
                        } else if mgr.sbxrunning {
                            HStack {
                                Text("Running...")
                                ProgressView()
                            }
                        } else if mgr.sbxattempted && mgr.sbxfailed {
                            Image(systemName: "xmark.circle")
                        }
                    }) {
                        Button("Escape Sandbox", action: {
                            mgr.sbxescape()
                        })
                        .disabled(!mgr.dsready || mgr.sbxready || mgr.sbxrunning || isdebugged())
                    }
                }
            }
        } header: {
            HeaderLabel(text: "Kernel Read Write", icon: "externaldrive")
        } footer: {
            if isdebugged() {
                Text("Not available while a debugger is attached.")
            }
        }
    }

    private func initializeHybridSystem() {
        let manager = mgr
        guard !isdebugged(), manager.dsready, manager.hasOffsets,
              !manager.vfsrunning, !manager.sbxrunning else { return }
        if manager.vfsready {
            if !manager.sbxready { manager.sbxescape() }
            return
        }
        // The stages share native kernel state. Finish VFS before opening the
        // sandbox, while still attempting sandbox if VFS itself fails.
        manager.vfsinit { _ in
            guard manager.dsready, manager.hasOffsets,
                  !manager.vfsrunning, !manager.sbxrunning else { return }
            if !manager.sbxready { manager.sbxescape() }
        }
    }
    
    private var RCSection: some View {
        Group {
            #if !DISABLE_REMOTECALL
            Section {
                // init remotecall
                LabeledContent(content: {
                    if mgr.rcready {
                        Image(systemName: "checkmark.circle")
                    } else if mgr.rcrunning {
                        HStack {
                            Text("Running...")
                            ProgressView()
                        }
                    } else if mgr.rcfailed {
                        Image(systemName: "xmark.circle")
                    }
                }) {
                    Button("Initalize RemoteCall", action: {
                        mgr.rcinit(process: "SpringBoard", migbypass: false) { success in
                            if success {
                                mgr.logmsg("rc init succeeded!")
                                let pid = mgr.rccall(name: "getpid")
                                mgr.logmsg("remote getpid() returned: \(pid)")
                            } else {
                                mgr.logmsg("rc init failed")
                                mgr.rcfailed = true
                            }
                        }
                    })
                    .disabled(!mgr.dsready || isdebugged() || mgr.rcrunning || mgr.rcready)
                }
                
                // destroy remotecall
                if mgr.rcready {
                    Button("Destroy Remotecall", action: {
                        mgr.rcdestroy()
                    })
                }
            } header: {
                HeaderLabel(text: "RemoteCall", icon: "syringe")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let error = mgr.rcLastError ?? mgr.sbProc?.lastError {
                        Text("Error: \(error)")
                            .foregroundColor(.red)
                    }
                    if RemoteCall.isLiveContainerRuntime() && !RemoteCall.isLiveProcessRuntime() {
                        Text("RemoteCall needs a PAC-enabled LiveContainer launch context. The main exploit may still work when RemoteCall is unavailable.")
                    }
                    if isdebugged() {
                        Text("Not available when a debugger is attached.")
                    }
                    Text("RemoteCall is relatively unstable and may not work properly.")
                    if isIOS16() {
                        Text("iOS 16 tip: Open Control Center after tapping Initialize RemoteCall. This significantly improves the success rate and speed.")
                            .fontWeight(.semibold)
                            .foregroundColor(.orange)
                        Text("If initialization fails after about 2 minutes, respring, relaunch Eagle, and try again.")
                            .fontWeight(.semibold)
                            .foregroundColor(.red)
                    }
                }
                .font(.footnote)
            }
            #endif
        }
    }
    
    private var ActionsSection: some View {
        Section(header: HeaderLabel(text: "Actions", icon: "wrench.and.screwdriver")) {
            if EagleFeatureProfile.includes(.respringAction) {
                Button("Respring", action: {
                    mgr.respring()
                })
            }
            
            if EagleFeatureProfile.includes(.panicAction) {
                Button("Panic!", action: {
                    mgr.panic()
                })
            }
            
            if isdebugged() {
                Button("Detach Debugger", action: {
                    exit(0)
                })
            }
        }
    }
    
    private var DebugSection: some View {
        Group {
            if weonadebugbuild_pjbweouttahereexclamationmark {
                if mgr.dsready {
                    Section(header: HeaderLabel(text: "Debug Only", icon: "ant")) {
                        LabeledContent("kernel_base") {
                            Text(String(format: "0x%llx", mgr.kernbase))
                                .font(.system(.body, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        LabeledContent("kernel_slide") {
                            Text(String(format: "0x%llx", mgr.kernslide))
                                .font(.system(.body, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var InlineLogsSection: some View {
        if selectedlogsdisplaymode == .content {
            Section {
                ScrollView {
                    if loggernobs {
                        let combined = logger.logs.joined(separator: "\n")
                        Text(combined)
                            .font(.system(size: 13, design: .monospaced))
                            .lineSpacing(1)
                            .textSelection(.enabled)
                            .onTapGesture {
                                UIPasteboard.general.string = combined
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }
                    } else {
                        ForEach(Array(logger.logs.enumerated()), id: \.offset) { _, log in
                            Text(log)
                                .font(.system(size: 13, design: .monospaced))
                                .lineSpacing(1)
                                .textSelection(.enabled)
                                .onTapGesture {
                                    UIPasteboard.general.string = log
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                        }
                    }
                }
                .frame(height: 250)
                
                Button("Copy All") {
                    UIPasteboard.general.string = logger.logs.joined(separator: "\n\n")
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }
                
                Button("Clear") {
                    if !logger.clearWithResult() {
                        EagleNotifications.shared.show(
                            title: EagleLocalization.text(
                                en: "Logs could not be cleared", es: "No se pudieron borrar los registros"
                            ),
                            message: EagleLocalization.text(
                                en: "Eagle kept the visible logs. Try again after log storage is available.",
                                es: "Eagle conservó los registros visibles. Inténtalo de nuevo cuando el almacenamiento esté disponible."
                            ),
                            kind: .error
                        )
                    }
                }
                .foregroundColor(.red)
            } header: {
                HeaderLabel(text: "Logs", icon: "terminal")
            }
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(EagleAccessManager())
}
