import SwiftUI
import UniformTypeIdentifiers

struct EagleCompatibilityCenterView: View {
    @ObservedObject private var accessManager = EagleAccessManager.shared
    @ObservedObject private var passcodeAccess = EaglePasscodeScreenAccess.legacy(manager: .shared)
    @ObservedObject private var walletAccess = EagleWalletCardAccess.live
    @ObservedObject private var alternateFiles = EagleHotd0gAccessState.shared
    @AppStorage(EagleReleaseChannel.storageKey)
    private var channelRaw = EagleReleaseChannel.stable.rawValue
    @ScaledMetric(relativeTo: .subheadline) private var statusIconSize: CGFloat = 28
    @State private var showingLogs = false
    @State private var choosingCarrierFolder = false

    private var channel: EagleReleaseChannel {
        EagleFeaturePolicy.channel(from: channelRaw)
    }

    private var support: EagleSupportAssessment {
        eagleSupportAssessment()
    }

    private var island: EagleDynamicIslandCompatibility {
        .current
    }

    private var prepareAllowedOnDevice: Bool {
        support.allowsPrepare && !island.isSimulator
    }

    private var featureAvailability: EagleCompatibilityFeatures {
        let simulator = island.isSimulator
        let experimentalWallpapers = !simulator && EagleWallpaperGalleryAccess.showsExperimentalInstallation
        return EagleCompatibilityFeatures(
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
    }

    var body: some View {
        let features = featureAvailability
        List {
            Section {
                statusRow(
                    title: EagleLocalization.text(en: "Prepare engine", es: "Motor de preparación"),
                    value: supportTitle,
                    systemImage: supportIcon,
                    color: supportColor
                )

                statusRow(
                    title: EagleLocalization.text(en: "Dynamic Island hardware", es: "Hardware de Isla Dinámica"),
                    value: islandTitle,
                    systemImage: islandIcon,
                    color: islandColor
                )

                statusRow(
                    title: EagleLocalization.text(en: "Device", es: "Dispositivo"),
                    value: island.displayModel,
                    systemImage: "iphone",
                    color: .blue
                )

                Text(EagleLocalization.text(
                    en: support.message(spanish: false),
                    es: support.message(spanish: true)
                ))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                contrastHeader(EagleLocalization.text(en: "This device", es: "Este dispositivo"))
            }

            Section {
                statusRow(
                    title: EagleProductFeature.wallpapers.title,
                    value: EagleLocalization.text(en: "Preview and share", es: "Previsualiza y comparte"),
                    systemImage: "photo.on.rectangle",
                    color: .blue
                )
                statusRow(
                    title: EagleLocalization.text(en: "Eagle Composer", es: "Eagle Composer"),
                    value: EagleLocalization.text(en: "Import photos and videos", es: "Importa fotos y videos"),
                    systemImage: "photo.on.rectangle.angled",
                    color: .blue
                )
            } header: {
                contrastHeader(EagleLocalization.text(en: "Use without Prepare", es: "Usa sin Preparar"))
            }

            Section {
                systemFeatureRow(
                    EagleLocalization.text(en: "Install wallpapers", es: "Instalar fondos"),
                    systemImage: "photo",
                    status: features.wallpaperInstallation
                )
                systemFeatureRow(
                    EagleLocalization.text(en: "Apply Dock themes", es: "Aplicar temas del Dock"),
                    systemImage: "dock.rectangle",
                    status: features.dockEffects
                )
                systemFeatureRow(
                    EagleLocalization.text(en: "Apply Island themes", es: "Aplicar temas de Isla"),
                    systemImage: "capsule",
                    status: features.islandEffects
                )
                systemFeatureRow(
                    EagleLocalization.text(en: "Aura Studio", es: "Aura Studio"),
                    systemImage: "sparkles",
                    status: features.auraStudio
                )
                systemFeatureRow(
                    EagleLocalization.text(en: "Apply passcode themes", es: "Aplicar temas del código"),
                    systemImage: "lock",
                    status: features.passcodeThemes,
                    overrideValue: !passcodeAccess.isReady && !accessManager.dsready && !island.isSimulator
                        ? alternativeFileStatus : nil
                )
                systemFeatureRow(
                    EagleLocalization.text(en: "Apply Wallet artwork", es: "Aplicar diseños de Wallet"),
                    systemImage: "creditcard",
                    status: features.walletArtwork,
                    overrideValue: walletAccess.providerIdentifier == "hotd0g-card" &&
                        !walletAccess.canMutate && !island.isSimulator
                        ? alternativeFileStatus : nil
                )
            } header: {
                contrastHeader(EagleLocalization.text(en: "Apply on this device", es: "Aplicar en este dispositivo"))
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(EagleLocalization.text(
                        en: "Each feature checks its own requirements. Applying and restoring need separate device tests.",
                        es: "Cada función comprueba sus requisitos. La aplicación y la restauración se prueban por separado en el dispositivo."
                    ))
                    if [16, 26].contains(ProcessInfo.processInfo.operatingSystemVersion.majorVersion) {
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
            }

            if (!support.allowsPrepare || !accessManager.dsready || alternateFiles.hasCarrier) &&
                !island.isSimulator {
                Section {
                    Button {
                        choosingCarrierFolder = true
                    } label: {
                        Label(
                            walletAccess.providerIdentifier == "hotd0g-card"
                                ? EagleLocalization.text(
                                    en: "Choose access folder for Card and Passcode",
                                    es: "Elegir carpeta de acceso para Card y Passcode"
                                  )
                                : EagleLocalization.text(
                                    en: "Choose access folder for Passcode",
                                    es: "Elegir carpeta de acceso para Passcode"
                                  ),
                            systemImage: "folder.badge.plus"
                        )
                    }
                    if alternateFiles.hasCarrier {
                        Label(
                            walletAccess.providerIdentifier == "hotd0g-card"
                                ? EagleLocalization.text(
                                    en: "Folder saved. Card and Passcode check their own files when opened.",
                                    es: "Carpeta guardada. Card y Passcode comprueban sus propios archivos al abrirse."
                                  )
                                : EagleLocalization.text(
                                    en: "Folder saved. Passcode checks its exact cache when requested.",
                                    es: "Carpeta guardada. Passcode comprueba su caché exacta cuando lo solicitas."
                                  ),
                            systemImage: "checkmark.circle"
                        )
                        .foregroundStyle(.secondary)
                        if walletAccess.providerIdentifier == "hotd0g-card" {
                            Button {
                                walletAccess.refreshProbe()
                            } label: {
                                Label(
                                    EagleLocalization.text(
                                        en: "Check Card access again",
                                        es: "Volver a comprobar el acceso a Card"
                                    ),
                                    systemImage: "arrow.clockwise"
                                )
                            }
                        }
                        Button(EagleLocalization.text(en: "Forget access folder", es: "Olvidar carpeta de acceso")) {
                            do { try alternateFiles.clear() }
                            catch { alternateFiles.record(error) }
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
                } header: {
                    contrastHeader(EagleLocalization.text(
                        en: "Alternative file access", es: "Acceso alternativo a archivos"
                    ))
                } footer: {
                    Text(walletAccess.providerIdentifier == "hotd0g-card"
                        ? EagleLocalization.text(
                            en: "Choose a folder under On My iPhone. This does not run Prepare or enable Island and Dock. Card and Passcode become available only after checking their exact files. Forgetting the folder releases Eagle's file grants.",
                            es: "Elige una carpeta en En mi iPhone. Esto no ejecuta Preparar ni habilita Isla y Dock. Card y Passcode solo estarán disponibles tras comprobar sus archivos exactos. Olvidar la carpeta libera los permisos de archivo de Eagle."
                          )
                        : EagleLocalization.text(
                            en: "Choose a folder under On My iPhone. This does not run Prepare. Passcode must verify its exact cache; Card continues using Prepare on this iOS. Forgetting the folder releases Eagle's file grants.",
                            es: "Elige una carpeta en En mi iPhone. Esto no ejecuta Preparar. Passcode debe verificar su caché exacta; Card sigue usando Preparar en este iOS. Olvidar la carpeta libera los permisos de archivo de Eagle."
                          ))
                }
            }

            Section {
                Picker(
                    EagleLocalization.text(en: "Feature channel", es: "Canal de funciones"),
                    selection: Binding(
                        get: { channel },
                        set: {
                            channelRaw = $0.rawValue
                            EagleFeaturePolicy.persist($0)
                        }
                    )
                ) {
                    ForEach(EagleReleaseChannel.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel(EagleLocalization.text(en: "Feature channel", es: "Canal de funciones"))
                .accessibilityValue(channel.title)
                .accessibilityHint(EagleLocalization.text(
                    en: "Choose the feature channel. Each feature still has its own requirements.",
                    es: "Elige el canal de funciones. Cada función sigue teniendo sus propios requisitos."
                ))

                Text(channel == .stable
                    ? EagleLocalization.text(en: "Shows the standard Eagle features.", es: "Muestra las funciones habituales de Eagle.")
                    : channel.explanation)
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                ForEach(EagleProductFeature.allCases) { feature in
                    let enabled = EagleFeaturePolicy.allows(feature, channel: channel)
                    HStack(spacing: 12) {
                        Image(systemName: enabled ? "checkmark.circle.fill" : "lock.circle")
                            .font(.body)
                            .foregroundStyle(enabled ? Color.green : Color.secondary)
                            .frame(width: 24)
                        Text(feature.title)
                            .foregroundStyle(enabled ? .primary : .secondary)
                        Spacer(minLength: 12)
                        Text(feature.minimumChannel.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                Color(uiColor: .tertiarySystemFill),
                                in: Capsule()
                            )
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(feature.title)
                    .accessibilityValue(enabled
                        ? EagleLocalization.text(en: "Enabled", es: "Habilitada")
                        : EagleLocalization.text(
                            en: "Requires \(feature.minimumChannel.title)",
                            es: "Requiere \(feature.minimumChannel.title)"
                        ))
                }
            } header: {
                Text(EagleLocalization.text(en: "Feature policy", es: "Política de funciones"))
            } footer: {
                Text(EagleLocalization.text(
                    en: "Changing channel changes real feature availability. It never changes the supported iOS range or bypasses Prepare safety checks.",
                    es: "Cambiar el canal modifica la disponibilidad real de funciones. Nunca cambia el rango de iOS compatible ni evita las comprobaciones de Preparar."
                ))
            }

            Section {
                Button {
                    showingLogs = true
                } label: {
                    Label(
                        EagleLocalization.text(en: "Open live logs", es: "Abrir logs en vivo"),
                        systemImage: "terminal"
                    )
                }

            } header: {
                Text(EagleLocalization.text(en: "Support", es: "Soporte"))
            }

            // Each card is a section of its own, so its rounded edges are not clipped against the row
            // above, and its buttons keep their normal size and titles inside the list.
            Section {
                EagleSupportSnapshotCard()
                    .labelStyle(.titleAndIcon)
                    .controlSize(.large)
                    .buttonBorderShape(.capsule)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            Section {
                EaglePrepareReportButton()
                    .buttonBorderShape(.capsule)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } footer: {
                Text(EagleLocalization.text(
                    en: "The snapshot contains no logs. A diagnostic report is created only when you request it and never runs during Prepare.",
                    es: "El resumen no contiene logs. El reporte de diagnóstico se crea solo cuando lo solicitas y nunca se ejecuta durante Preparar."
                ))
            }
        }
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

    private func contrastHeader(_ title: String) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .capsule)
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            .padding(.leading, -6)
            .accessibilityAddTraits(.isHeader)
    }

    private func systemFeatureRow(
        _ title: String,
        systemImage: String,
        status: EagleCompatibilityFeatures.Status,
        overrideValue: String? = nil
    ) -> some View {
        statusRow(
            title: title,
            value: overrideValue ?? featureStatusTitle(status),
            systemImage: systemImage,
            color: status == .checksRequired ? .blue : .secondary
        )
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
        }
    }

    @ViewBuilder
    private func statusRow(
        title: String,
        value: String,
        systemImage: String,
        color: Color
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                statusIcon(systemImage, color: color)
                Text(title)
                Spacer(minLength: 12)
                Text(value)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    statusIcon(systemImage, color: color)
                    Text(title)
                }
                Text(value)
                    .foregroundStyle(.secondary)
                    .padding(.leading, statusIconSize + 12)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    @ViewBuilder
    private func statusIcon(_ systemImage: String, color: Color) -> some View {
        Image(systemName: systemImage)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(color)
            .frame(width: statusIconSize, height: statusIconSize)
            .background(
                color.opacity(0.14),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
    }

    private var supportTitle: String {
        if island.isSimulator {
            return EagleLocalization.text(en: "Prepare unavailable", es: "Preparar no disponible")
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

    private var supportIcon: String {
        prepareAllowedOnDevice ? "checkmark.shield.fill" : "xmark.shield.fill"
    }

    private var supportColor: Color {
        if !prepareAllowedOnDevice { return .red }
        switch support.status {
        case .supported: return .green
        case .testedNeedsMoreTesting, .possible: return .orange
        case .unsupported: return .red
        }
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

    private var islandIcon: String {
        island.availability == .supported
            ? "capsule.fill"
            : "capsule"
    }

    private var islandColor: Color {
        switch island.availability {
        case .supported: return .green
        case .unsupported: return .secondary
        case .unknown: return .orange
        }
    }
}
