// Extracted from SettingsView.swift, created by ruter on 29.03.26.

import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LaboratoryToolsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var mgr: EagleAccessManager
    @AppStorage(EagleReleaseChannel.storageKey)
    private var channelRaw = EagleReleaseChannel.stable.rawValue
    @AppStorage(EaglePreferenceKeys.accessMethod) private var selectedMethod: EagleAccessMethod = .hybrid
    @AppStorage("stashKRW") private var stashKRW: Bool = false
    @AppStorage("keepSpringBoardRemoteCallAliveIOS16") private var keepSpringBoardRemoteCallAliveIOS16: Bool = false

    @State private var dlingkcache: Bool = false
    @State private var showkcacheimport: Bool = false
    @State private var importingkcache: Bool = false
    @State private var showkcachetips: Bool = false
    @State private var stashingKRWNow: Bool = false

    @AppStorage("rcDockUnlimited") private var rcDockUnlimited: Bool = false

    private var channel: EagleReleaseChannel {
        EagleFeaturePolicy.channel(from: channelRaw)
    }

    private var advancedToolsAllowed: Bool {
        EagleFeaturePolicy.allows(.advancedSystemTools, channel: channel)
    }

    private var laboratoryHelpFooter: Text {
        let format = EagleLocalization.text(
            en: "Deleting and fetching the kernelcache again may fix some issues. Follow [Eagle on Telegram](%@) for updates.",
            es: "Borrar y volver a obtener el kernelcache puede resolver algunos problemas. Sigue a [Eagle en Telegram](%@) para recibir novedades."
        )
        return Text(LocalizedStringKey(String(format: format, EagleLinks.telegram.absoluteString)))
    }

    private var laboratoryIntro: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                SettingsIcon(systemImage: "testtube.2", size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(EagleLocalization.text(en: "System laboratory", es: "Laboratorio del sistema"))
                        .font(.headline)
                    Text("Kernelcache · Offsets · RemoteCall")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                laboratoryStatus(EagleLocalization.text(en: "Access", es: "Acceso"), ready: mgr.dsready)
                laboratoryStatus("Offsets", ready: mgr.hasOffsets)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func laboratoryStatus(_ title: String, ready: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(ready ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 7, height: 7)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(ready ? Color.primary : Color.secondary)
            Text(ready
                 ? EagleLocalization.text(en: "Ready", es: "Listo")
                 : EagleLocalization.text(en: "Not ready", es: "Sin preparar"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }

    var body: some View {
        NavigationStack {
            List {
                laboratorySections
            }
            .eagleSettingsList(title: EagleLocalization.text(en: "Laboratory Tools", es: "Herramientas de Laboratorio"), dismiss: dismiss)
            .fileImporter(isPresented: $showkcacheimport, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    importingkcache = true
                    DispatchQueue.global(qos: .userInitiated).async {
                        let shouldStopAccess = url.startAccessingSecurityScopedResource()
                        defer {
                            if shouldStopAccess {
                                url.stopAccessingSecurityScopedResource()
                            }
                        }
                        let outcome: EagleKernelCachePublication.ImportResult
                        let cacheReservation = EagleKernelCacheOperation.tryBegin()
                        if cacheReservation != nil, let docs = FileManager.default.urls(
                            for: .documentDirectory, in: .userDomainMask
                        ).first {
                            outcome = EagleKernelCachePublication.importFile(
                                from: url,
                                to: docs.appendingPathComponent("kernelcache").path,
                                validatePublished: { dlkcache() }
                            )
                        } else {
                            outcome = cacheReservation == nil ? .busy : .rejected
                        }
                        if case .recoveryFailed = outcome {
                            eagle_clear_cached_kernelcache_preferences()
                        }
                        DispatchQueue.main.async {
                            switch outcome {
                            case .applied:
                                mgr.hasOffsets = true
                                mgr.logmsg("Imported kernelcache and verified offsets")
                            case .appliedWithBackup:
                                mgr.hasOffsets = true
                                mgr.logmsg("Imported kernelcache; a previous backup remains")
                            case .busy:
                                mgr.logmsg("Kernelcache import deferred: another operation is running")
                                Alertinator.shared.alert(
                                    title: EagleLocalization.text(en: "Kernelcache busy", es: "Kernelcache ocupado"),
                                    body: EagleLocalization.text(
                                        en: "Eagle is busy with another operation. Try again when it finishes.",
                                        es: "Eagle está ocupado con otra operación. Reinténtalo cuando termine."
                                    )
                                )
                            case .rejected:
                                mgr.hasOffsets = false
                                mgr.logmsg("Kernelcache import rejected; previous cache was preserved")
                                Alertinator.shared.alert(
                                    title: EagleLocalization.text(en: "Kernelcache import failed", es: "Falló la importación del kernelcache"),
                                    body: EagleLocalization.text(
                                        en: "The file was rejected or its offsets could not be resolved. The previous cache was kept when available.",
                                        es: "Se rechazó el archivo o no se pudieron resolver sus offsets. Se conservó el caché anterior cuando existía."
                                    )
                                )
                            case .recoveryFailed:
                                mgr.hasOffsets = false
                                mgr.logmsg("Kernelcache import failed; recovery needs manual cleanup")
                                Alertinator.shared.alert(
                                    title: EagleLocalization.text(en: "Kernelcache recovery incomplete", es: "Recuperación del kernelcache incompleta"),
                                    body: EagleLocalization.text(
                                        en: "Eagle could not verify the kernelcache or recovery copy after import. If present, the recovery copy is in Eagle's Documents as kernelcache.eagle-previous. Keep it and contact support before trying again.",
                                        es: "Eagle no pudo verificar el kernelcache ni la copia de recuperación después de importar. Si existe, la copia está en Documentos de Eagle como kernelcache.eagle-previous. Consérvala y contacta con soporte antes de reintentar."
                                    )
                                )
                            }
                            importingkcache = false
                            if let cacheReservation {
                                EagleKernelCacheOperation.finish(cacheReservation)
                            }
                        }
                    }
                case .failure:
                    break
                }
            }
        }
        // Applies to this sheet only, not to the rest of Eagle.
        .preferredColorScheme(.dark)
    }

    // MARK: - Laboratory

    @ViewBuilder
    private var laboratorySections: some View {
        Section {
            laboratoryIntro
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
        }

        if !advancedToolsAllowed {
            Section {
                Label(
                    EagleLocalization.text(
                        en: "Choose the Laboratory channel on Customize to use these tools.",
                        es: "Elige el canal Laboratorio en Personalizar para usar estas herramientas."
                    ),
                    systemImage: "lock.fill"
                )
                .foregroundStyle(.secondary)
            }
        } else {
            Section {
                Picker(
                    EagleLocalization.text(en: "Access method", es: "Método de acceso"),
                    selection: $selectedMethod
                ) {
                    ForEach(EagleAccessMethod.allCases, id: \.self) { method in
                        Text(method.rawValue).tag(method)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel(EagleLocalization.text(en: "Access method", es: "Método de acceso"))
                .onChange(of: selectedMethod) { newValue in
                    EaglePreferenceMigration.persistAccessMethod(newValue.rawValue)
                }

                NavigationLink(destination: OffsetManagementView()) {
                    SettingsRowLabel(EagleLocalization.text(en: "Modify offsets", es: "Modificar offsets"), systemImage: "list.number")
                }
            } header: {
                Text(EagleLocalization.text(en: "Access", es: "Acceso"))
            }

            Section {
                if !mgr.hasOffsets {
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
                        HStack {
                            SettingsRowLabel(
                                dlingkcache
                                    ? EagleLocalization.text(en: "Fetching kernelcache…", es: "Obteniendo kernelcache…")
                                    : EagleLocalization.text(en: "Fetch kernelcache", es: "Obtener kernelcache"),
                                systemImage: "arrow.down.circle.fill"
                            )
                            Spacer()
                            if dlingkcache { ProgressView() }
                        }
                    }
                    .disabled(dlingkcache || !mgr.dsready)

                    Button {
                        guard !importingkcache else { return }
                        showkcacheimport = true
                    } label: {
                        HStack {
                            SettingsRowLabel(
                                importingkcache
                                    ? EagleLocalization.text(en: "Importing kernelcache…", es: "Importando kernelcache…")
                                    : EagleLocalization.text(en: "Import kernelcache", es: "Importar kernelcache"),
                                systemImage: "square.and.arrow.down.fill"
                            )
                            Spacer()
                            if importingkcache { ProgressView() }
                        }
                    }
                    .disabled(dlingkcache || importingkcache)

                    DisclosureGroup(isExpanded: $showkcachetips) {
                        kernelcacheSteps
                    } label: {
                        SettingsRowLabel(EagleLocalization.text(en: "How to get a kernelcache", es: "Cómo obtener un kernelcache"), systemImage: "questionmark.circle.fill")
                    }
                }
                Button(role: .destructive) {
                    Alertinator.shared.alert(
                        title: EagleLocalization.text(en: "Clear kernelcache data?", es: "¿Borrar los datos del kernelcache?"),
                        body: EagleLocalization.text(
                            en: "This removes Eagle's active kernelcache and saved offsets only when no recovery copy is pending. If a recovery copy exists, Eagle stops and keeps the data.",
                            es: "Esto quita el kernelcache activo y los offsets guardados solo cuando no hay una copia de recuperación pendiente. Si existe una, Eagle detiene la limpieza y conserva los datos."
                        ),
                        actionLabel: EagleLocalization.text(en: "Delete", es: "Borrar"),
                        action: { clearKcacheData() }
                    )
                } label: {
                    SettingsRowLabel(EagleLocalization.text(en: "Remove kernelcache", es: "Quitar kernelcache"), systemImage: "trash.fill")
                }
                .disabled(dlingkcache || importingkcache)
            } header: {
                Text("Kernelcache")
            } footer: {
                if EagleKernelCachePublication.backupMayExist(at: eagleKernelCachePath() ?? "") {
                    Text(EagleLocalization.text(
                        en: "A previous kernelcache copy is saved in Eagle's Documents as kernelcache.eagle-previous. Automatic fetch pauses while it remains. Keep it and contact support if capture or import failed.",
                        es: "Hay una copia anterior en Documentos de Eagle como kernelcache.eagle-previous. La captura automática se pausa mientras esté allí. Consérvala y contacta con soporte si falló la captura o importación."
                    )) + Text("\n\n") + laboratoryHelpFooter
                } else if !mgr.hasOffsets && (!mgr.dsready || (!mgr.vfsready && !mgr.sbxready)) {
                    Text(EagleLocalization.text(
                        en: "Prepare Eagle before fetching the kernelcache.",
                        es: "Prepara Eagle antes de obtener el kernelcache."
                    )) + Text("\n\n") + laboratoryHelpFooter
                } else {
                    laboratoryHelpFooter
                }
            }

            #if !DISABLE_REMOTECALL
            Section {
                Toggle(isOn: $stashKRW) {
                    SettingsRowLabel(EagleLocalization.text(en: "Stash KRW primitives", es: "Guardar primitivas KRW"), systemImage: "archivebox.fill")
                }
                .onChange(of: stashKRW) { enabled in
                    if enabled && isIOS16() {
                        Alertinator.shared.alert(
                            title: EagleLocalization.text(en: "iOS 16 warning", es: "Aviso para iOS 16"),
                            body: EagleLocalization.text(
                                en: "Saving KRW on iOS 16 is currently unstable. If it fails, stash KRW manually a few more times.",
                                es: "Guardar KRW en iOS 16 todavía es inestable. Si falla, guárdalo manualmente unas cuantas veces más."
                            )
                        )
                    }
                }

                if isIOS16() {
                    Toggle(isOn: $keepSpringBoardRemoteCallAliveIOS16) {
                        SettingsRowLabel(EagleLocalization.text(en: "Keep SpringBoard RemoteCall alive", es: "Mantener RemoteCall de SpringBoard"), systemImage: "antenna.radiowaves.left.and.right")
                    }

                    Button {
                        guard !stashingKRWNow else { return }
                        stashingKRWNow = true
                        mgr.stashKRWToLaunchd { success in
                            stashingKRWNow = false
                            if success {
                                Alertinator.shared.alert(
                                    title: EagleLocalization.text(en: "KRW stashed", es: "KRW guardado"),
                                    body: EagleLocalization.text(
                                        en: "KRW primitives were stashed to launchd.",
                                        es: "Las primitivas KRW se guardaron en launchd."
                                    )
                                )
                            } else {
                                let error = mgr.rcLastError ?? EagleLocalization.text(
                                    en: "Try stashing KRW manually a few more times.",
                                    es: "Intenta guardar KRW manualmente unas cuantas veces más."
                                )
                                Alertinator.shared.alert(
                                    title: EagleLocalization.text(en: "Could not stash KRW", es: "No se pudo guardar KRW"),
                                    body: error
                                )
                            }
                        }
                    } label: {
                        HStack {
                            SettingsRowLabel(
                                stashingKRWNow
                                    ? EagleLocalization.text(en: "Stashing KRW to launchd…", es: "Guardando KRW en launchd…")
                                    : EagleLocalization.text(en: "Stash KRW to launchd now", es: "Guardar KRW en launchd ahora"),
                                systemImage: "tray.and.arrow.down.fill"
                            )
                            Spacer()
                            if stashingKRWNow { ProgressView() }
                        }
                    }
                    .disabled(!mgr.dsready || mgr.rcrunning || stashingKRWNow)
                }

                Toggle(isOn: $rcDockUnlimited) {
                    SettingsRowLabel(EagleLocalization.text(en: "Allow more than 10 Dock icons", es: "Permitir más de 10 iconos en el Dock"), systemImage: "dock.rectangle")
                }
            } header: {
                Text("RemoteCall")
            } footer: {
                if isIOS16() {
                    Text(EagleLocalization.text(
                        en: "If Eagle closes while RemoteCall is active, SpringBoard may respring.",
                        es: "Si Eagle se cierra con RemoteCall activo, SpringBoard puede hacer respring."
                    ))
                    .foregroundStyle(.orange)
                }
            }
            #endif
        }
    }

    private var kernelcacheSteps: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(EagleLocalization.text(en: "On a Mac:", es: "En un Mac:"))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
            Text(EagleLocalization.text(en: "1. Download the IPSW tool.", es: "1. Descarga la herramienta IPSW."))
            Link("github.com/blacktop/ipsw/releases",
                 destination: URL(string: "https://github.com/blacktop/ipsw/releases")!)
            Text(EagleLocalization.text(en: "2. Extract it and open Terminal in that folder.", es: "2. Descomprímela y abre Terminal en esa carpeta."))
            Text(EagleLocalization.text(en: "3. Extract the kernel:", es: "3. Extrae el kernel:"))
            Text("./ipsw extract --kernel [ipsw]")
                .font(.system(.caption2, design: .monospaced))
                .textSelection(.enabled)
                .foregroundStyle(.primary)
            Text(EagleLocalization.text(
                en: "4. Send the kernelcache file to your iPhone (for example via iCloud) and choose it with Import kernelcache.",
                es: "4. Pasa el archivo kernelcache al iPhone (por ejemplo con iCloud) y elígelo con Importar kernelcache."
            ))
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.vertical, 4)
    }

    private func clearKcacheData() {
        guard EagleKernelCacheOperation.tryRun({ clearKcacheDataUnlocked() }) != nil else {
            mgr.logmsg("Kernelcache cleanup deferred: another operation is running")
            Alertinator.shared.alert(
                title: EagleLocalization.text(en: "Kernelcache busy", es: "Kernelcache ocupado"),
                body: EagleLocalization.text(
                    en: "Eagle is busy with another operation. Try again when it finishes.",
                    es: "Eagle está ocupado con otra operación. Reinténtalo cuando termine."
                )
            )
            return
        }
    }

    private func clearKcacheDataUnlocked() {
        let fm = FileManager.default
        guard let docsPath = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
            mgr.logmsg("Failed to locate Documents for kernelcache cleanup")
            return
        }
        let kernelcacheDocPath = docsPath.appendingPathComponent("kernelcache").path
        guard !EagleKernelCachePublication.backupMayExist(at: kernelcacheDocPath) else {
            mgr.logmsg("Kernelcache cleanup blocked: previous recovery copy must be preserved")
            Alertinator.shared.alert(
                title: EagleLocalization.text(en: "Recovery copy preserved", es: "Copia de recuperación conservada"),
                body: EagleLocalization.text(
                    en: "Eagle kept the previous kernelcache copy. Keep the app's data and contact support before removing it.",
                    es: "Eagle conservó la copia anterior del kernelcache. Mantén los datos de la app y contacta con soporte antes de quitarla."
                )
            )
            return
        }
        let cachesRemoved = EagleKernelCachePublication.removeStoredCaches(at: kernelcacheDocPath)
        if !cachesRemoved {
            mgr.logmsg("Kernelcache cleanup incomplete: active cache or previous backup remains")
        }

        eagle_clear_cached_kernelcache_preferences()

        let tempPath = NSTemporaryDirectory()
        let tempFiles = ["kernelcache.release.ipad", "kernelcache.release.iphone", "kernelcache.release.ipad3", "kernelcache.release.iphone14,3"]

        var tempFilesRemoved = true
        for file in tempFiles {
            let path = tempPath + file
            if !EagleKernelCachePublication.removeExactFile(at: path) {
                tempFilesRemoved = false
                mgr.logmsg("Failed to delete temp kernelcache: \(file)")
            }
        }

        if cachesRemoved && tempFilesRemoved {
            mgr.logmsg("Kernelcache data cleared")
        } else {
            mgr.logmsg("Kernelcache data only partially cleared")
        }
        mgr.hasOffsets = false
    }
}
