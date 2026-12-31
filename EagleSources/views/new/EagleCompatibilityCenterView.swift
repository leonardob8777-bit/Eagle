import SwiftUI
import UniformTypeIdentifiers

struct EagleCompatibilityCenterView: View {
    @ObservedObject private var prepareAvailability = EaglePrepareAvailability.shared
    @ObservedObject private var accessManager = EagleAccessManager.shared
    @ObservedObject private var passcodeAccess = EaglePasscodeScreenAccess.legacy(manager: .shared)
    @ObservedObject private var walletAccess = EagleWalletCardAccess.live
    @ObservedObject private var alternateFiles = EagleHotd0gAccessState.shared
    @AppStorage(EagleReleaseChannel.storageKey)
    private var channelRaw = EagleReleaseChannel.stable.rawValue
    @State private var showingLogs = false
    @State private var choosingCarrierFolder = false

    private var channel: EagleReleaseChannel {
        EagleFeaturePolicy.channel(from: channelRaw)
    }

    private var support: EagleSupportAssessment {
        eagleSupportAssessment()
    }

    private var preparePresentation: EaglePreparePresentation {
        prepareAvailability.presentation
    }

    private var providerAdmission: EagleProviderFeatureAdmission {
        let context = EagleAccessContext(
            version: ProcessInfo.processInfo.operatingSystemVersion,
            machine: island.modelIdentifier,
            systemBuild: eagleSystemBuild()
        )
        let route = EagleAccessComposition.select(for: context)
        return EagleProviderFeatureAdmission.assess(
            context: context,
            route: route,
            fullPrepareBackendRegistered: route.map {
                EaglePrepareEngineRegistry.make(for: $0) != nil
            } ?? false
        )
    }

    private var island: EagleDynamicIslandCompatibility {
        .current
    }

    private var islandCandidate: EagleProviderFeatureAdmission.IslandCandidate {
        providerAdmission.islandCandidate(
            hardware: EagleProviderFeatureAdmission.IslandHardware(
                rawValue: island.availability.rawValue
            ) ?? .unknown
        )
    }

    private var prepareAllowedOnDevice: Bool {
        providerAdmission.canStartFullPrepare && !island.isSimulator
    }

    private var featureAvailability: EagleCompatibilityFeatures {
        let simulator = island.isSimulator
        let experimentalWallpapers = !simulator && EagleWallpaperGalleryAccess.showsExperimentalInstallation
        var features = EagleCompatibilityFeatures(
            prepareAllowed: prepareAllowedOnDevice,
            effectsReady: !simulator && accessManager.dsready,
            dockEffectsSupportedOS: EagleSpringBoardEffectIdentity.supportsRenderer(
                ProcessInfo.processInfo.operatingSystemVersion,
                surface: .dock, modelIdentifier: island.modelIdentifier
            ),
            islandEffectsSupportedOS: EagleSpringBoardEffectIdentity.supportsRenderer(
                ProcessInfo.processInfo.operatingSystemVersion,
                surface: .island, modelIdentifier: island.modelIdentifier
            ),
            passcodeReady: !simulator && passcodeAccess.isReady,
            walletMutationReady: !simulator && walletAccess.canMutate,
            canApplyIslandOnDevice: island.canAttemptLiveIslandAura,
            experimentalWallpapers: experimentalWallpapers,
            wallpaperExperimentPaused: experimentalWallpapers &&
                EaglePosterBoardExperimentPolicy.mutationPaused,
            canAttemptWallpaperInstallation: !simulator && !experimentalWallpapers &&
                EagleWallpaperGalleryAccess.live.canAttemptInstallation()
        )
        features.terminusIntegrationPending = providerAdmission.provider == .terminus
        features.islandHardwareAbsent = island.availability == .unsupported
        let effects = EagleSupportSnapshot.effectPresentation(
            manager: accessManager,
            version: ProcessInfo.processInfo.operatingSystemVersion,
            simulator: simulator, support: support,
            modelIdentifier: island.modelIdentifier
        )
        features.dockPresentation = effects.dock
        features.islandPresentation = effects.island
        features.auraPresentation = effects.aura
        features.walletDiscoveryReady = !simulator && walletAccess.canDiscover
        return features
    }

    var body: some View {
        let features = featureAvailability
        List {
            deviceSection
            featuresSection(features)
            folderSection
            channelSection
            supportSection
        }
        .environment(\.defaultMinListRowHeight, 44)
        .modifier(EagleSettingsSpacing(top: 4))
        .tint(.primary)
        .eagleScreenBackdrop()
        .navigationTitle(EagleLocalization.text(en: "Compatibility", es: "Compatibilidad"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingLogs) {
            LogsView(logger: globallogger)
        }
        .onAppear { walletAccess.refreshProbeIfNeeded() }
        .onChange(of: alternateFiles.generation) { _ in
            walletAccess.refreshProbeIfNeeded()
            passcodeAccess.refreshAlternativeAvailability()
        }
        .fileImporter(
            isPresented: $choosingCarrierFolder,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do { try alternateFiles.configure(url: url) }
                catch { alternateFiles.record(error) }
            case .failure(let error):
                alternateFiles.record(error)
            }
        }
    }

    @ViewBuilder
    private var deviceSection: some View {
        Section {
            HStack(spacing: 0) {
                EagleStatusCell(
                    title: EagleLocalization.text(en: "Device", es: "Dispositivo"), value: island.displayModel
                )
                Divider()
                    .padding(.vertical, 4)
                    .padding(.trailing, 18)
                EagleStatusCell(
                    title: EagleLocalization.text(en: "Dynamic Island hardware", es: "Hardware de Isla Dinámica"),
                    value: islandTitle, color: islandColor
                )
            }
            VStack(alignment: .leading, spacing: 4) {
                EagleStatusCell(
                    title: EagleLocalization.text(en: "Prepare engine", es: "Motor de preparación"),
                    value: supportTitle, color: supportColor
                )
                Text(EagleLocalization.text(
                    en: prepareMessage(spanish: false),
                    es: prepareMessage(spanish: true)
                ))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 6)
            }
            if providerAdmission.provider == .terminus {
                VStack(alignment: .leading, spacing: 4) {
                    EagleStatusCell(
                        title: EagleLocalization.text(
                            en: "Island route evidence", es: "Evidencia de ruta Island"
                        ),
                        value: islandCandidateTitle,
                        color: islandCandidate == .noIslandHardware ? .secondary : .orange
                    )
                    Text(EagleLocalization.text(
                        en: "This describes hardware and upstream Terminus data only. Eagle's iOS 27 renderer and live SpringBoard result still need verification before Apply.",
                        es: "Esto describe solo el hardware y los datos de Terminus. El motor visual de Eagle en iOS 27 y el resultado real de SpringBoard aún requieren verificación antes de Aplicar."
                    ))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func featuresSection(_ features: EagleCompatibilityFeatures) -> some View {
        Section {
            statusRow(
                title: EagleProductFeature.wallpapers.title,
                value: EagleLocalization.text(en: "Preview and share", es: "Previsualiza y comparte"),
                works: true
            )
            systemFeatureRow(
                EagleLocalization.text(en: "Install wallpapers", es: "Instalar fondos"),
                status: features.wallpaperInstallation
            )
            systemFeatureRow(
                EagleLocalization.text(en: "Apply Dock themes", es: "Aplicar temas del Dock"),
                status: features.dockEffects
            )
            systemFeatureRow(
                EagleLocalization.text(en: "Apply Island themes", es: "Aplicar temas de Isla"),
                status: features.islandEffects
            )
            systemFeatureRow(
                EagleLocalization.text(en: "Aura Studio", es: "Aura Studio"),
                status: features.auraStudio
            )
            systemFeatureRow(
                EagleLocalization.text(en: "Apply passcode themes", es: "Aplicar temas del código"),
                status: features.passcodeThemes,
                overrideValue: !passcodeAccess.isReady && !accessManager.dsready && !island.isSimulator
                    ? alternativeFileStatus : nil
            )
            systemFeatureRow(
                EagleLocalization.text(en: "Apply Wallet artwork", es: "Aplicar diseños de Wallet"),
                status: features.walletArtwork,
                overrideValue: walletAccess.providerIdentifier == "hotd0g-card" &&
                    !walletAccess.canDiscover && !island.isSimulator
                    ? alternativeFileStatus : nil
            )
            DisclosureGroup {
                explanation
            } label: {
                SettingsRowLabel(EagleLocalization.text(en: "How it works", es: "Cómo funciona"))
            }
            .disclosureGroupStyle(EagleDisclosureStyle())
        }
    }

    @ViewBuilder
    private var folderSection: some View {
        if (!support.allowsPrepare || !accessManager.dsready || alternateFiles.hasCarrier) &&
            !island.isSimulator {
            Section {
                Button {
                    choosingCarrierFolder = true
                } label: {
                    SettingsRowLabel(
                        walletAccess.providerIdentifier == "hotd0g-card"
                            ? EagleLocalization.text(
                                en: "Choose access folder for Card and Passcode",
                                es: "Elegir carpeta de acceso para Card y Passcode"
                              )
                            : EagleLocalization.text(
                                en: "Choose access folder for Passcode",
                                es: "Elegir carpeta de acceso para Passcode"
                              )
                    )
                }
                if alternateFiles.hasCarrier {
                    Text(
                        walletAccess.providerIdentifier == "hotd0g-card"
                            ? EagleLocalization.text(
                                en: "Folder saved. Card and Passcode check their own files when opened.",
                                es: "Carpeta guardada. Card y Passcode comprueban sus propios archivos al abrirse."
                              )
                            : EagleLocalization.text(
                                en: "Folder saved. Passcode checks its exact cache when requested.",
                                es: "Carpeta guardada. Passcode comprueba su caché exacta cuando lo solicitas."
                              )
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    if walletAccess.providerIdentifier == "hotd0g-card" {
                        Button {
                            walletAccess.refreshProbe()
                        } label: {
                            SettingsRowLabel(EagleLocalization.text(
                                en: "Check Card access again",
                                es: "Volver a comprobar el acceso a Card"
                            ))
                        }
                    }
                    Button {
                        do { try alternateFiles.clear() }
                        catch { alternateFiles.record(error) }
                    } label: {
                        SettingsRowLabel(EagleLocalization.text(en: "Forget access folder", es: "Olvidar carpeta de acceso"))
                    }
                }
                if let message = alternateFiles.message {
                    Text(message).foregroundStyle(.red)
                }
                if let cardProbeMessage = alternateFiles.cardProbeMessage {
                    Text("Card · \(cardProbeMessage)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let passcodeProbeStage = alternateFiles.passcodeProbeStage {
                    Text("Passcode · \(passcodeProbeStage)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Text(walletAccess.providerIdentifier == "hotd0g-card"
                    ? EagleLocalization.text(
                        en: "Choose a folder under On My iPhone. This does not run Prepare or enable Island and Dock. Card and Passcode become available only after checking their exact files. Forgetting the folder releases Eagle's file grants.",
                        es: "Elige una carpeta en En mi iPhone. Esto no ejecuta Preparar ni habilita Isla y Dock. Card y Passcode solo estarán disponibles tras comprobar sus archivos exactos. Olvidar la carpeta libera los permisos de archivo de Eagle."
                      )
                    : EagleLocalization.text(
                        en: "Choose a folder under On My iPhone. This does not run Prepare. Passcode must verify its exact cache; Card continues using Prepare on this iOS. Forgetting the folder releases Eagle's file grants.",
                        es: "Elige una carpeta en En mi iPhone. Esto no ejecuta Preparar. Passcode debe verificar su caché exacta; Card sigue usando Preparar en este iOS. Olvidar la carpeta libera los permisos de archivo de Eagle."
                      ))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var channelSection: some View {
        Section {
            Text(EagleLocalization.text(en: "Feature channel", es: "Canal de funciones"))
                .fontWeight(.medium)
                .accessibilityHidden(true)
                .listRowSeparator(.hidden, edges: .bottom)
            EagleChannelBar(selected: channel, inCard: true) {
                channelRaw = $0.rawValue
                EagleFeaturePolicy.persist($0)
            }
            .accessibilityHint(EagleLocalization.text(
                en: "Choose the feature channel. Each feature still has its own requirements.",
                es: "Elige el canal de funciones. Cada función sigue teniendo sus propios requisitos."
            ))
            .listRowSeparator(.hidden)

            // As tall as the longest of the three: changing from one to another moves nothing.
            ZStack(alignment: .topLeading) {
                ForEach(EagleReleaseChannel.allCases) { option in
                    Text(option == .stable
                        ? EagleLocalization.text(en: "Shows the standard Eagle features.", es: "Muestra las funciones habituales de Eagle.")
                        : option.explanation)
                        .opacity(option == channel ? 1 : 0)
                        .accessibilityHidden(option != channel)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .animation(.easeInOut(duration: 0.2), value: channel)

            DisclosureGroup {
                ForEach(EagleProductFeature.allCases) { feature in
                    let enabled = EagleFeaturePolicy.allows(feature, channel: channel)
                    HStack(spacing: 12) {
                        Text(feature.title)
                            .foregroundStyle(enabled ? .primary : .secondary)
                        Spacer(minLength: 12)
                        Text(enabled
                            ? EagleLocalization.text(en: "Enabled", es: "Habilitada")
                            : EagleLocalization.text(
                                en: "Requires \(feature.minimumChannel.title)",
                                es: "Requiere \(feature.minimumChannel.title)"
                            ))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                Text(EagleLocalization.text(
                    en: "Changing channel changes real feature availability. It never changes the supported iOS range or bypasses Prepare safety checks.",
                    es: "Cambiar el canal modifica la disponibilidad real de funciones. Nunca cambia el rango de iOS compatible ni evita las comprobaciones de Preparar."
                ))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } label: {
                SettingsRowLabel(EagleLocalization.text(en: "Feature policy", es: "Política de funciones"))
            }
            .disclosureGroupStyle(EagleDisclosureStyle())
        }
    }

    @ViewBuilder
    private var supportSection: some View {
        Section {
            Button {
                showingLogs = true
            } label: {
                SettingsRowLabel(EagleLocalization.text(en: "Open live logs", es: "Abrir logs en vivo"))
            }
            EagleSupportSnapshotCard()
                .padding(.vertical, 6)
            EaglePrepareReportButton(inCard: true)
                .padding(.vertical, 6)
        } footer: {
            Text(EagleLocalization.text(
                en: "The snapshot contains no logs. A diagnostic report is created only when you request it and never runs during Prepare.",
                es: "El resumen no contiene logs. El reporte de diagnóstico se crea solo cuando lo solicitas y nunca se ejecuta durante Preparar."
            ))
        }
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(EagleLocalization.text(
                en: "Each feature checks its own requirements. Applying and restoring need separate device tests.",
                es: "Cada función comprueba sus requisitos. La aplicación y la restauración se prueban por separado en el dispositivo."
            ))
            if [16, 26, 27].contains(ProcessInfo.processInfo.operatingSystemVersion.majorVersion) {
                Text(EagleLocalization.text(
                    en: "On this iOS release, a SpringBoard receipt does not confirm the visible result. Check Apply and Restore on the device and share a diagnostic report if either fails.",
                    es: "En esta versión de iOS, una respuesta de SpringBoard no confirma el resultado visible. Comprueba Aplicar y Restaurar en el dispositivo y comparte un reporte de diagnóstico si fallan."
                ))
            }
            Text(EagleLocalization.text(
                en: "Kamui and worse_query remain diagnostic wallpaper experiments. Import and Restore are paused while selective removal is unsafe.",
                es: "Kamui y worse_query siguen como experimentos de diagnóstico de fondos. Importar y Restaurar están en pausa mientras la eliminación selectiva no sea segura."
            ))
            if EagleWallpaperGalleryAccess.showsExperimentalInstallation {
                Text(EagleLocalization.text(
                    en: "Create may send with a saved PosterBoard ID but cannot verify or restore that item. Gallery's separate App Group import and Restore are paused until selective removal is safe.",
                    es: "Crear puede enviar con un ID de PosterBoard guardado, pero no puede verificar ni restaurar ese elemento. La importación y Restaurar de Galería mediante App Group están en pausa hasta que la eliminación selectiva sea segura."
                ))
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    private func systemFeatureRow(
        _ title: String,
        status: EagleCompatibilityFeatures.Status,
        overrideValue: String? = nil
    ) -> some View {
        statusRow(title: title, value: overrideValue ?? featureStatusTitle(status),
                  works: status == .checksRequired, color: featureStatusColor(status))
    }

    private var alternativeFileStatus: String {
        alternateFiles.hasCarrier
            ? EagleLocalization.text(en: "File access not verified", es: "Acceso a archivos sin verificar")
            : EagleLocalization.text(en: "Choose access folder", es: "Elige una carpeta de acceso")
    }

    private func featureStatusTitle(_ status: EagleCompatibilityFeatures.Status) -> String {
        switch status {
        case .requiresPrepare:
            return EagleLocalization.text(en: "Requires Prepare", es: "Requiere Preparar")
        case .prepareUnavailable:
            return EagleLocalization.text(en: "Prepare unavailable", es: "Preparar no disponible")
        case .checksRequired:
            return EagleLocalization.text(en: "Checked when applying", es: "Se comprueba al aplicar")
        case .unsupportedOS:
            return EagleLocalization.text(en: "Renderer unavailable on this iOS", es: "El motor visual no está disponible en este iOS")
        case .islandUnavailable:
            return EagleLocalization.text(en: "Unavailable on this device", es: "No disponible en este dispositivo")
        case .experimental:
            return EagleLocalization.text(en: "Device testing pending", es: "Prueba en dispositivo pendiente")
        case .experimentalPaused:
            return EagleLocalization.text(en: "Import and Restore paused", es: "Importar y Restaurar en pausa")
        case .nativeIntegrationPending:
            return EagleLocalization.text(en: "Native integration pending", es: "Integración nativa pendiente")
        case .checkingCompatibility:
            return EagleLocalization.text(en: "Checking compatibility…", es: "Comprobando compatibilidad…")
        case .compatibilityUnverified:
            return EagleLocalization.text(en: "Compatibility not verified", es: "Compatibilidad sin verificar")
        case .islandHardwareUnverified:
            return EagleLocalization.text(en: "Island hardware not verified", es: "Hardware de Island sin verificar")
        case .safetyLocked:
            return EagleLocalization.text(en: "Safety lock active", es: "Bloqueo de seguridad activo")
        case .readOnlyFiles:
            return EagleLocalization.text(en: "Read access verified; editing not verified", es: "Lectura verificada; edición sin verificar")
        }
    }

    private func featureStatusColor(_ status: EagleCompatibilityFeatures.Status) -> Color {
        switch status {
        case .checksRequired: return .green
        case .checkingCompatibility, .compatibilityUnverified, .islandHardwareUnverified,
             .readOnlyFiles, .experimental, .experimentalPaused, .nativeIntegrationPending:
            return .orange
        case .safetyLocked: return .red
        default: return .secondary.opacity(0.4)
        }
    }

    /// What it is, how it is and, at a glance, whether it can be used here.
    private func statusRow(title: String, value: String, works: Bool, color: Color? = nil) -> some View {
        HStack(spacing: 12) {
            SettingsRowLabel(title, detail: value)
            Spacer(minLength: 12)
            Circle()
                .fill(color ?? (works ? Color.green : Color.secondary.opacity(0.4)))
                .frame(width: 8, height: 8)
        }
        .listRowInsets(EdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 18))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    private var supportTitle: String {
        if prepareAvailability.isChecking {
            return EagleLocalization.text(en: "Checking compatibility…", es: "Comprobando compatibilidad…")
        }
        if prepareAvailability.canRetryMetadata {
            return EagleLocalization.text(en: "Compatibility not verified", es: "Compatibilidad sin verificar")
        }
        if island.isSimulator {
            return EagleLocalization.text(en: "Prepare unavailable", es: "Preparar no disponible")
        }
        if preparePresentation.showsSelectedRouteAvailability {
            return EagleLocalization.text(en: "Prepare available", es: "Preparar disponible")
        }
        if providerAdmission.provider == .terminus {
            if providerAdmission.canStartFullPrepare {
                return EagleLocalization.text(en: "Terminus experimental", es: "Terminus experimental")
            }
            return providerAdmission.canRunKernelCheck
                ? (providerAdmission.terminusProfile == nil
                    ? EagleLocalization.text(en: "Terminus diagnosis", es: "Diagnóstico Terminus")
                    : EagleLocalization.text(en: "Terminus kernel check", es: "Prueba de kernel Terminus"))
                : EagleLocalization.text(en: "Terminus profile only", es: "Solo perfil Terminus")
        }
        switch support.status {
        case .supported:
            return EagleLocalization.text(en: "Supported", es: "Compatible")
        case .testedNeedsMoreTesting:
            return EagleLocalization.text(en: "Limited testing", es: "Pruebas limitadas")
        case .possible:
            return support.allowsPrepare
                ? (support.reason == .iphone16IOS185KernelStageLab
                    ? EagleLocalization.text(en: "Laboratory", es: "Laboratorio")
                    : EagleLocalization.text(en: "Experimental", es: "Experimental"))
                : EagleLocalization.text(en: "Prepare unavailable", es: "Preparar no disponible")
        case .unsupported:
            return EagleLocalization.text(en: "Unsupported", es: "No compatible")
        }
    }

    private var supportColor: Color {
        if prepareAvailability.isChecking || prepareAvailability.canRetryMetadata { return .orange }
        if preparePresentation.showsSelectedRouteAvailability { return .green }
        if providerAdmission.provider == .terminus && !island.isSimulator { return .orange }
        if !prepareAllowedOnDevice { return .red }
        switch support.status {
        case .supported: return .green
        case .testedNeedsMoreTesting, .possible: return .orange
        case .unsupported: return .red
        }
    }

    private func prepareMessage(spanish: Bool) -> String {
        if prepareAvailability.isChecking || prepareAvailability.canRetryMetadata {
            return prepareAvailability.message(spanish: spanish)
        }
        if preparePresentation.showsSelectedRouteAvailability {
            return preparePresentation.message(spanish: spanish)
        }
        if providerAdmission.provider == .terminus,
           providerAdmission.terminusProfile == nil {
            let target = "\(island.modelIdentifier) / \(eagleSystemBuild() ?? "build unknown")"
            if providerAdmission.canStartFullPrepare {
                return spanish
                    ? "Terminus puede intentar Preparar en \(target) sin un perfil upstream exacto. Cada función comprobará por separado su acceso, aplicación y restauración."
                    : "Terminus can attempt Prepare on \(target) without an exact upstream profile. Each feature checks its own access, Apply and Restore separately."
            }
            return spanish
                ? "Puedes ejecutar el diagnóstico Terminus en \(target), aunque no hay un perfil upstream exacto. El motor registrará su resultado o rechazo para el reporte; Preparar y las funciones de Eagle siguen sin habilitarse."
                : "You can run Terminus diagnosis on \(target) without an exact upstream profile. The engine records its result or rejection for the report; Prepare and Eagle features remain unavailable."
        }
        guard let profile = providerAdmission.terminusProfile else {
            return support.message(spanish: spanish)
        }
        let target = "\(profile.machine) / \(profile.systemBuild)"
        if providerAdmission.canStartFullPrepare {
            return spanish
                ? "Terminus tiene un perfil exacto para \(target). Preparar está disponible como intento; cada función comprueba por separado su acceso, aplicación y restauración."
                : "Terminus has an exact profile for \(target). Prepare is available as an attempt; each feature checks its own access, Apply and Restore separately."
        }
        if providerAdmission.canRunKernelCheck {
            if !profile.supportsMappedKernelIO {
                return spanish
                    ? "Terminus tiene un perfil exacto para \(target). La prueba aislada está disponible, pero el perfil no publica lectura y escritura de kernel mapeadas; ninguna función de Eagle queda habilitada."
                    : "Terminus has an exact profile for \(target). The isolated check is available, but this profile does not publish mapped kernel read and write; no Eagle feature is enabled."
            }
            return spanish
                ? "Terminus tiene un perfil exacto para \(target). Solo está disponible la prueba aislada del kernel; aún no habilita las funciones de Eagle."
                : "Terminus has an exact profile for \(target). Only the isolated kernel check is available; it does not enable Eagle features yet."
        }
        return spanish
            ? "Terminus registra \(target), pero este perfil no publica lectura y escritura de kernel mapeadas para la integración actual de Eagle."
            : "Terminus lists \(target), but this profile does not publish mapped kernel read and write for Eagle's current integration."
    }

    private var islandTitle: String {
        switch island.availability {
        case .supported:
            return EagleLocalization.text(en: "Available", es: "Disponible")
        case .unsupported:
            return EagleLocalization.text(en: "Not present", es: "No presente")
        case .unknown:
            return EagleLocalization.text(en: "Needs verification", es: "Requiere verificación")
        }
    }

    private var islandCandidateTitle: String {
        switch islandCandidate {
        case .mappedKernelAndSpringBoardDemo:
            return EagleLocalization.text(
                en: "Upstream KRW + SpringBoard demo profile",
                es: "Perfil upstream con KRW y demo SpringBoard"
            )
        case .mappedKernelProfile:
            return EagleLocalization.text(
                en: "Mapped KRW profile; no SpringBoard demo",
                es: "Perfil KRW mapeado; sin demo SpringBoard"
            )
        case .profileWithoutMappedKernelIO:
            return EagleLocalization.text(
                en: "Profile without mapped KRW",
                es: "Perfil sin KRW mapeado"
            )
        case .generalDiagnosis:
            return EagleLocalization.text(
                en: "General diagnosis; no exact profile",
                es: "Diagnóstico general; sin perfil exacto"
            )
        case .hardwareUnverified:
            return EagleLocalization.text(
                en: "Island hardware needs verification",
                es: "Hardware Island por verificar"
            )
        case .noIslandHardware:
            return EagleLocalization.text(
                en: "Island hardware absent",
                es: "Sin hardware Island"
            )
        case .notTerminus:
            return ""
        }
    }

    private var islandColor: Color {
        switch island.availability {
        case .supported: return .green
        case .unsupported: return .secondary
        case .unknown: return .orange
        }
    }
}
