import SwiftUI

enum EagleAccessState: Equatable {
    case idle
    case preparing(String, Double?)
#if EAGLE_A18_PREPARE_LAB
    case kernelStageReady(String)
#endif
    case ready
    case failed(String)
}

struct EagleAccessView: View {
    @ObservedObject private var mgr = EagleAccessManager.shared
    @ObservedObject private var laraProbe = EagleLaraKernelProbe.shared
    @ObservedObject private var prepareAvailability = EaglePrepareAvailability.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var state: EagleAccessState = .idle
    @State private var prepareRequest = EaglePrepareRequestState()
#if EAGLE_A18_PREPARE_LAB
    @State private var labAttemptLocked = false
#endif

    let compact: Bool
    let autoStartRequest: UUID?
    let onReady: (() -> Void)?

    init(compact: Bool = false, autoStartRequest: UUID? = nil, onReady: (() -> Void)? = nil) {
        self.compact = compact
        self.autoStartRequest = autoStartRequest
        self.onReady = onReady
    }

    // Presentation only. `mgr.sbxready` still decides readiness and `prepare()` is untouched; these
    // states pace what the card shows so every step reads as the reaction to the one before:
    // touch -> press, release -> ripple + icon kick -> the button becomes the progress -> the icon
    // fills with it -> full: unlock, ring, success -> the button melts and the card settles.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var cardSpace
    @State private var showReady = false
    @State private var finishing = false
    @State private var ringBurst = false
    @State private var collapsing = false
    @State private var kick = false
    @State private var rippleOrigin: CGPoint?
    @State private var prepareTouch = EagleTouchAnchor()
    @State private var rippleKey = 0
    @State private var quarter = 0

    var body: some View {
        ZStack {
            if showReady {
                readyContent
                    .transition(.opacity)
            } else {
                preparationContent
                    .transition(.opacity)
            }
        }
        // One card for both states, so its height glides from Prepare to "ready" instead of jumping.
        .padding(compact ? 16 : 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(finishingVisual ? Color.green.opacity(0.45) : EagleVisualTheme.surfaceBorder(for: colorScheme),
                              lineWidth: 1)
        }
        .eagleSurfaceShadow(cornerRadius: 22)
        .animation(.spring(response: 0.5, dampingFraction: 0.88), value: showReady)
        .animation(.spring(response: 0.45, dampingFraction: 0.86), value: collapsing)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: phaseKey)
        .onAppear {
            prepareRequest.appear()
            showReady = mgr.sbxready
        }
        .onDisappear { prepareRequest.disappear() }
        .task(id: autoStartRequest) {
            guard !Task.isCancelled else { return }
            prepareRequest.appear()
            if let autoStartRequest {
                await requestPrepare(autoStart: autoStartRequest)
            } else {
                _ = await prepareAvailability.refreshIfNeeded()
            }
        }
        .onChange(of: mgr.sbxready) { ready in
            ready ? playFinish() : resetFinish()
        }
        .onChange(of: mgr.dsprogress) { progress in
            if mgr.dsrunning {
                state = .preparing(EagleLocalization.text(
                    en: "Preparing device",
                    es: "Preparando el dispositivo"
                ), progress)
            }
            // A light tick at each quarter: the progress is felt, not only seen.
            let reached = Int(min(max(progress, 0), 1) * 4)
            if mgr.dsrunning, reached > quarter, reached < 4 {
                quarter = reached
                UISelectionFeedbackGenerator().selectionChanged()
            }
        }
        .onChange(of: state) { value in
            switch value {
            case .ready:
                EagleNotifications.shared.result(true, title: "Eagle",
                    message: EagleLocalization.text(en: "Access is ready", es: "Acceso preparado"))
            case .failed(let message):
                EagleNotifications.shared.result(false, title: EagleLocalization.text(en: "Prepare", es: "Preparar"), message: message)
            default: break
            }
        }
#if EAGLE_A18_PREPARE_LAB
        .onAppear(perform: refreshA18LabAttemptLock)
#endif
    }

    /// Release on the button: firm haptic, a ripple from the touch point, and the icon receives the
    /// impulse a beat later. Then the untouched `prepare()` runs.
    private func tapPrepare() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        // Where the finger went down (`EagleTouchTracker`; a gesture here would block this very tap).
        rippleOrigin = prepareTouch.lastTouch ?? prepareTouch.center
        quarter = 0
        rippleKey += 1
        if !reduceMotion {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                withAnimation(.spring(response: 0.2, dampingFraction: 0.5)) { kick = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.55)) { kick = false }
                }
            }
        }
        Task { await requestPrepare() }
    }

    private func requestPrepare(autoStart: UUID? = nil) async {
        guard !isdebugged(), let token = prepareRequest.begin(
            autoStart: autoStart, busy: isBusy, ready: mgr.sbxready
        ) else { return }
        defer { prepareRequest.finish(token) }
        _ = await prepareAvailability.refreshIfNeeded(retry: prepareAvailability.canRetryMetadata)
        guard !Task.isCancelled, prepareRequest.isCurrent(token), !isBusy else { return }
        if mgr.sbxready {
            onReady?()
            return
        }
        guard canAttemptPrepare else {
            state = .failed(EagleLocalization.text(
                en: "Compatibility could not be validated. Retry compatibility or share a Prepare report.",
                es: "No se pudo validar la compatibilidad. Reintenta la compatibilidad o comparte un reporte de Preparar."
            ))
            return
        }
        prepare()
    }

    private var requestLoading: Bool {
        prepareRequest.isPending || prepareAvailability.isChecking
    }

    /// Full: the icon unlocks and throws a ring of light, then the button melts away and the same
    /// card settles into its compact "ready" form.
    private func playFinish() {
        guard !showReady else { return }
        if reduceMotion {
            showReady = true
            return
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.spring(response: 0.45, dampingFraction: 0.72)) { finishing = true }
        withAnimation(.easeOut(duration: 0.9)) { ringBurst = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard mgr.sbxready else { return }
            collapsing = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            guard mgr.sbxready else { return }
            showReady = true
            finishing = false
            ringBurst = false
            collapsing = false
        }
    }

    private func resetFinish() {
        finishing = false
        ringBurst = false
        collapsing = false
        showReady = false
        quarter = 0
    }

    /// True from the very frame the engine reports ready until the card settles.
    private var finishingVisual: Bool { finishing || (mgr.sbxready && !showReady) }

    /// What the button and the icon show as progress: full when finishing, the engine's value while
    /// preparing (nil until it reports one), empty otherwise.
    private var displayProgress: Double? {
        if finishingVisual { return 1 }
        if case .preparing(_, let progress) = state { return progress.map { min(max($0, 0), 1) } }
        return isBusy || requestLoading ? nil : 0
    }

    /// Changes whenever the card's content changes, to animate those changes as one.
    private var phaseKey: String {
        if finishingVisual { return "finishing" }
        switch state {
        case .preparing(let message, let progress): return "preparing|\(message)|\(progress == nil)"
        case .failed: return "failed"
        default: return isBusy || requestLoading ? "busy" : "idle"
        }
    }

    private var readyContent: some View {
        HStack(spacing: 12) {
            EagleAccessTile(busy: false, finishing: true, burst: false, level: 1, kick: false)
                .matchedGeometryEffect(id: "tile", in: cardSpace)
            VStack(alignment: .leading, spacing: 2) {
                Text(EagleLocalization.text(en: "Eagle is ready", es: "Eagle está lista"))
                    .font(.subheadline.weight(.semibold))
                Text(EagleLocalization.text(en: "Device prepared", es: "Dispositivo preparado"))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(EagleVisualTheme.secondaryText(for: colorScheme))
            }
            Spacer(minLength: 0)
        }
    }

    private var preparationContent: some View {
        let finishing = finishingVisual
        let progress = displayProgress
        return VStack(alignment: .leading, spacing: compact ? 12 : 16) {
            HStack(spacing: 12) {
                EagleAccessTile(busy: (isBusy || requestLoading) && !finishing, finishing: finishing, burst: ringBurst,
                                level: progress ?? 0.06, kick: kick)
                    .matchedGeometryEffect(id: "tile", in: cardSpace)

                Text(finishing ? EagleLocalization.text(en: "Ready", es: "Listo") : EagleLocalization.text(en: "Prepare", es: "Preparar"))
                    .font(.title3.weight(.semibold))
                    .contentTransition(.opacity)

                Spacer(minLength: 0)

                if finishing {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.green)
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                } else if isBusy || requestLoading {
                    EagleMarkSpinner(size: 24)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }

            if !collapsing {
                if finishing {
                    Text(EagleLocalization.text(en: "Device ready", es: "Dispositivo listo"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.green)
                        .transition(.opacity)
                } else {
                    switch state {
                    case .preparing(let message, _):
                        Text(message)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(EagleVisualTheme.secondaryText(for: colorScheme))
                            .id(message)
                            .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                                    removal: .opacity))

                    case .failed:
                        EmptyView()

#if EAGLE_A18_PREPARE_LAB
                    case .kernelStageReady(let message):
                        Label(message, systemImage: "checkmark.shield.fill")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.green)
#endif

                    default:
                        EmptyView()
                    }
                }

                if [.ios16Experimental, .ipados16Unverified,
                    .iphone16IOS185FieldWarning].contains(eagleSupportAssessment().reason) {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(EagleLocalization.text(
                                en: eagleSupportAssessment().message(spanish: false),
                                es: eagleSupportAssessment().message(spanish: true)
                            ))
                            Text(EagleLocalization.text(
                                en: "If it fails or the device restarts, use the report button below this card.",
                                es: "Si falla o el dispositivo se reinicia, usa el botón de reporte debajo de esta tarjeta."
                            ))
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                    }
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Button(action: tapPrepare) {
                    EaglePrepareButtonLabel(
                        title: finishing ? EagleLocalization.text(en: "Ready", es: "Listo") : buttonTitle,
                        progress: progress,
                        busy: (isBusy || requestLoading) && !finishing,
                        finishing: finishing,
                        rippleOrigin: rippleOrigin,
                        rippleKey: rippleKey)
                }
                .buttonStyle(EaglePrepareButtonStyle())
                .eagleTouchAnchor(prepareTouch)
                .allowsHitTesting(!finishing)
#if EAGLE_A18_PREPARE_LAB
                .disabled(isBusy || isKernelStageReady || labAttemptLocked || !canRequestPrepare || isdebugged())
#else
                .disabled(isBusy || !canRequestPrepare || isdebugged())
#endif
                .disabled(prepareRequest.isPending)
                .transition(.asymmetric(insertion: .opacity,
                                        removal: .opacity.combined(with: .scale(scale: 0.92, anchor: .top))))
            }
        }
    }

    private var isBusy: Bool {
        if laraProbe.running { return true }
        if case .preparing = state { return true }
        #if !DISABLE_REMOTECALL
        if mgr.rcrunning { return true }
        #endif
        return mgr.dsrunning || mgr.sbxrunning || mgr.vfsrunning || mgr.fileopinprogress
    }

    private var prepareAdmission: EaglePrepareViewAdmission {
        let context = EagleAccessContext(
            version: ProcessInfo.processInfo.operatingSystemVersion,
            machine: devicemachine(), systemBuild: eagleSystemBuild()
        )
        let route = EagleAccessComposition.select(for: context)
        return EaglePrepareViewAdmission(
            route: route,
            fullPrepareBackendRegistered: route.map {
                EaglePrepareEngineRegistry.make(for: $0) != nil
            } ?? false
        )
    }

    private var canAttemptPrepare: Bool {
#if EAGLE_A18_PREPARE_LAB
        return prepareAdmission.canAttemptPrepare(
            privateKernelStageLab: isA18KernelStageLabRuntime
        )
#else
        return prepareAdmission.canAttemptPrepare(privateKernelStageLab: false)
#endif
    }

    private var canRequestPrepare: Bool {
        canAttemptPrepare || prepareAvailability.canRequestPrepare
    }

#if EAGLE_A18_PREPARE_LAB
    private var isKernelStageReady: Bool {
        if case .kernelStageReady = state { return true }
        return false
    }
#endif

    private var buttonTitle: String {
        if prepareAvailability.isChecking {
            return EagleLocalization.text(en: "Checking compatibility…", es: "Comprobando compatibilidad…")
        }
        if !canAttemptPrepare, prepareAvailability.canRetryMetadata {
            return EagleLocalization.text(en: "Retry compatibility", es: "Reintentar compatibilidad")
        }
        if laraProbe.running {
            return EagleLocalization.text(en: "Preparing…", es: "Preparando…")
        }
        if isBusy { return EagleLocalization.text(en: "Preparing…", es: "Preparando…") }
        if isdebugged() { return EagleLocalization.text(en: "Disconnect Xcode", es: "Desconecta Xcode") }
#if EAGLE_A18_PREPARE_LAB
        if isA18KernelStageLabRuntime {
            if labAttemptLocked {
                return EagleLocalization.text(en: "Lab attempt recorded", es: "Intento de laboratorio registrado")
            }
            return EagleLocalization.text(en: "Test kernel stage once", es: "Probar etapa del kernel una vez")
        }
        if isKernelStageReady {
            return EagleLocalization.text(en: "Kernel stage verified", es: "Etapa del kernel verificada")
        }
#endif
        if case .failed = state { return EagleLocalization.text(en: "Try again", es: "Intentar otra vez") }
        if devicemachine().hasPrefix("iPad") {
            return EagleLocalization.text(en: "Prepare iPad", es: "Preparar iPad")
        }
        return EagleLocalization.text(en: "Prepare iPhone", es: "Preparar iPhone")
    }

    private func prepare() {
        guard !isBusy, canAttemptPrepare, !isdebugged() else { return }
#if EAGLE_A18_PREPARE_LAB
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let machine = devicemachine()
        let systemBuild = eagleSystemBuild()?.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let route = eaglePrepareExecutionRoute(
            version: version,
            machine: machine,
            systemBuild: systemBuild
        )
        if route == .a18KernelStageLab {
            guard let systemBuild else {
                state = .failed(EagleLocalization.text(
                    en: "The verified system build could not be read, so the private lab did not run.",
                    es: "No se pudo leer la compilación verificada del sistema, por lo que el laboratorio privado no se ejecutó."
                ))
                return
            }
            prepareA18KernelStageLab(
                route: route,
                machine: machine,
                systemBuild: systemBuild
            )
            return
        }
        if route == .blockedFieldRestart {
            state = .failed(EagleSupportAssessment(
                status: .unsupported,
                reason: .iphone16IOS185FieldRestart
            ).message(spanish: EagleLocalization.language == .spanish))
            return
        }
#endif
        state = .preparing(EagleLocalization.text(
            en: "Checking compatibility",
            es: "Comprobando compatibilidad"
        ), nil)

        if mgr.dsready {
            if mgr.usesEngineCompatibility {
                resolveOffsetsAndOpenSandbox()
                return
            }
            guard prepareAdmission.canResumeLegacyCompatibility(
                preparedEngineIdentifier: mgr.preparedEngineIdentifier
            ) else {
                failUnavailableCompatibilityPipeline()
                return
            }
            guard let cacheReservation = EagleKernelCacheOperation.tryBegin() else {
                state = .failed(EagleLocalization.text(
                    en: "Compatibility data is busy. Try again after the current operation finishes.",
                    es: "Los datos de compatibilidad están ocupados. Inténtalo al terminar la operación actual."
                ))
                return
            }
            offsets_init()
            resolveOffsetsAndOpenSandbox(cacheReservation: cacheReservation)
            return
        }

        mgr.run { success in
            guard success else {
                state = .failed(EagleLocalization.text(
                    en: "The device could not be prepared. You can try again.",
                    es: "No se pudo preparar el dispositivo. Puedes intentarlo de nuevo."
                ))
                return
            }
            resolveOffsetsAndOpenSandbox()
        }
    }

#if EAGLE_A18_PREPARE_LAB
    private func prepareA18KernelStageLab(
        route: EaglePrepareExecutionRoute,
        machine: String,
        systemBuild: String
    ) {
        guard !labAttemptLocked else {
            state = .failed(EagleLocalization.text(
                en: "This private lab already recorded an attempt for this iPhone and build.",
                es: "Este laboratorio privado ya registró un intento para este iPhone y esta compilación."
            ))
            return
        }
        guard !UserDefaults.standard.bool(forKey: "stashKRW") else {
            state = .failed(EagleLocalization.text(
                en: "Turn off Stash KRW primitives in Settings and restart Eagle before this isolated test. Nothing was run.",
                es: "Desactiva Guardar primitivas KRW en Ajustes y reinicia Eagle antes de esta prueba aislada. No se ejecutó nada."
            ))
            return
        }
        // A rejected cache reservation must not consume this lab's one-shot
        // journal record. Retain it through the native Prepare completion.
        guard let cacheReservation = EagleKernelCacheOperation.tryBegin() else {
            state = .failed(EagleLocalization.text(
                en: "Compatibility data is busy. Try again after the current operation finishes.",
                es: "Los datos de compatibilidad están ocupados. Inténtalo al terminar la operación actual."
            ))
            return
        }
        if mgr.dsready {
            guard let attemptID = beginA18LabAttempt(
                route: route, machine: machine, systemBuild: systemBuild
            ) else {
                EagleKernelCacheOperation.finish(cacheReservation)
                return
            }
            EagleKernelCacheOperation.finish(cacheReservation)
            guard hasVerifiedA18LabPrimitive else {
                EaglePrepareAttemptJournal.finish(
                    attemptID,
                    succeeded: false,
                    detail: "ready flag was set without complete proc/task/kernel-base references"
                )
                state = .failed(EagleLocalization.text(
                    en: "The kernel stage was incomplete. Do not retry; share a Prepare report.",
                    es: "La etapa del kernel quedó incompleta. No lo repitas; comparte un reporte de Preparar."
                ))
                mgr.quarantineRemoteCall(
                    reason: "A18 lab rejected incomplete kernel primitive references"
                )
                return
            }
            EaglePrepareAttemptJournal.finish(
                attemptID,
                succeeded: true,
                detail: "reused verified primitive; sandbox was not started"
            )
            state = .kernelStageReady(EagleLocalization.text(
                en: "Kernel access was already ready. Sandbox was not started in this lab.",
                es: "El acceso al kernel ya estaba listo. El laboratorio no abrió el sandbox."
            ))
            mgr.quarantineRemoteCall(
                reason: "A18 kernel-stage lab stops before RemoteCall and sandbox"
            )
            return
        }

        state = .preparing(EagleLocalization.text(
            en: "Checking isolated kernel-stage admission",
            es: "Comprobando la admisión de la etapa aislada del kernel"
        ), nil)
        var attemptID: String?
        mgr.runLab(cacheReservation: cacheReservation, onAdmitted: {
            guard let identifier = beginA18LabAttempt(
                route: route, machine: machine, systemBuild: systemBuild
            ) else { return false }
            attemptID = identifier
            EaglePrepareAttemptJournal.mark(identifier, stage: .darkSwordRunning)
            return true
        }) { success in
            guard let attemptID else {
                // Journal refusal already gave the user its exact reason.
                // A route or native lease denial must remain retryable.
                if case .failed = state { return }
                state = .failed(EagleLocalization.text(
                    en: "The isolated kernel stage was not admitted. No attempt was recorded; try again after native work finishes.",
                    es: "No se admitió la etapa aislada del kernel. No se registró ningún intento; inténtalo al terminar el trabajo nativo."
                ))
                return
            }
            guard success, hasVerifiedA18LabPrimitive else {
                EaglePrepareAttemptJournal.finish(
                    attemptID,
                    succeeded: false,
                    detail: success
                        ? "DarkSword ready flag lacked complete proc/task/kernel-base references"
                        : "DarkSword returned without a verified primitive"
                )
                state = .failed(EagleLocalization.text(
                    en: "The isolated kernel stage failed. Do not retry; share a Prepare report.",
                    es: "Falló la etapa aislada del kernel. No lo repitas; comparte un reporte de Preparar."
                ))
                if success {
                    mgr.quarantineRemoteCall(
                        reason: "A18 lab rejected incomplete kernel primitive references"
                    )
                }
                return
            }

            EaglePrepareAttemptJournal.finish(
                attemptID,
                succeeded: true,
                detail: "kernel primitive verified; compatibility data and sandbox were intentionally skipped"
            )
            state = .kernelStageReady(EagleLocalization.text(
                en: "Kernel stage verified. This lab intentionally skipped compatibility data and sandbox access.",
                es: "Etapa del kernel verificada. Este laboratorio omitió intencionalmente los datos de compatibilidad y el acceso al sandbox."
            ))
            mgr.quarantineRemoteCall(
                reason: "A18 kernel-stage lab stops before RemoteCall and sandbox"
            )
        }
    }

    private func beginA18LabAttempt(
        route: EaglePrepareExecutionRoute, machine: String, systemBuild: String
    ) -> String? {
        let beginResult = EaglePrepareAttemptJournal.begin(
            route: route.rawValue, machine: machine, systemBuild: systemBuild
        )
        let attemptID: String
        switch beginResult {
        case .started(let identifier):
            attemptID = identifier
        case .alreadyRecorded:
            labAttemptLocked = true
            state = .failed(EagleLocalization.text(
                en: "This private lab already recorded an attempt for this iPhone and build.",
                es: "Este laboratorio privado ya registró un intento para este iPhone y esta compilación."
            ))
            return nil
        case .unavailable:
            state = .failed(EagleLocalization.text(
                en: "Eagle could not create the durable test record, so the kernel stage was not started.",
                es: "Eagle no pudo crear el registro duradero de la prueba, por lo que no inició la etapa del kernel."
            ))
            return nil
        }
        labAttemptLocked = true
        state = .preparing(EagleLocalization.text(
            en: "Testing the isolated kernel stage",
            es: "Probando la etapa aislada del kernel"
        ), nil)
        offsets_init()
        EaglePrepareAttemptJournal.mark(attemptID, stage: .offsetsInitialized)
        return attemptID
    }

    private var hasVerifiedA18LabPrimitive: Bool {
        mgr.currentProcessAddress() != 0 &&
            mgr.currentTaskAddress() != 0 &&
            mgr.currentKernelBase() != 0
    }

    private var isA18KernelStageLabRuntime: Bool {
        eaglePrepareExecutionRoute(
            version: ProcessInfo.processInfo.operatingSystemVersion,
            machine: devicemachine(),
            systemBuild: eagleSystemBuild()
        ) == .a18KernelStageLab
    }

    private func refreshA18LabAttemptLock() {
        guard isA18KernelStageLabRuntime,
              let build = eagleSystemBuild()?.trimmingCharacters(
                  in: .whitespacesAndNewlines
              ),
              !build.isEmpty else {
            labAttemptLocked = false
            return
        }
        labAttemptLocked = EaglePrepareAttemptJournal.hasRecordedAttempt(
            route: EaglePrepareExecutionRoute.a18KernelStageLab.rawValue,
            machine: devicemachine(),
            systemBuild: build
        )
    }
#endif

    private func failUnavailableCompatibilityPipeline() {
        state = .failed(EagleLocalization.text(
            en: "The selected provider has no matching compatibility pipeline in Eagle.",
            es: "El proveedor seleccionado no tiene un flujo de compatibilidad correspondiente en Eagle."
        ))
    }

    private func resolveOffsetsAndOpenSandbox(cacheReservation existingReservation: UUID? = nil) {
        if mgr.usesEngineCompatibility {
            if let existingReservation { EagleKernelCacheOperation.finish(existingReservation) }
            resolvePreparedEngineCompatibility()
            return
        }
        guard prepareAdmission.canResumeLegacyCompatibility(
            preparedEngineIdentifier: mgr.preparedEngineIdentifier
        ) else {
            if let existingReservation { EagleKernelCacheOperation.finish(existingReservation) }
            failUnavailableCompatibilityPipeline()
            return
        }
        if mgr.hasOffsets {
            openSandbox(cacheReservation: existingReservation)
            return
        }

        state = .preparing(EagleLocalization.text(
            en: "Getting compatibility data for your iPhone",
            es: "Obteniendo compatibilidad para tu iPhone"
        ), nil)
        let cacheCapture = mgr.kernelCacheCapture
        DispatchQueue.global(qos: .userInitiated).async {
            guard let cacheReservation = existingReservation ?? EagleKernelCacheOperation.tryBegin() else {
                DispatchQueue.main.async {
                    state = .failed(EagleLocalization.text(
                        en: "Compatibility data is busy. Try again after the current operation finishes.",
                        es: "Los datos de compatibilidad están ocupados. Inténtalo al terminar la operación actual."
                    ))
                }
                return
            }
            let outcome = fetchkcache(capture: cacheCapture, reservation: cacheReservation,
                                      validatePublished: { dlkcache() })
            DispatchQueue.main.async {
                mgr.hasOffsets = outcome == .loaded
                if outcome == .loaded {
                    // Transfer the same reservation through sandbox rather
                    // than leave a window for Clear between these stages.
                    openSandbox(cacheReservation: cacheReservation)
                } else {
                    EagleKernelCacheOperation.finish(cacheReservation)
                    state = .failed(outcome == .recoveryRequired
                        ? EagleLocalization.text(
                            en: "The captured cache could not be verified. If present, the recovery copy is in Eagle's Documents as kernelcache.eagle-previous. Automatic fetch pauses while it remains. Keep it and contact support before retrying.",
                            es: "No se pudo verificar el caché capturado. Si existe, la copia está en Documentos de Eagle como kernelcache.eagle-previous. La captura automática se pausa mientras esté allí. Consérvala y contacta con soporte antes de reintentar."
                        )
                        : EagleLocalization.text(
                            en: "Compatibility data could not be prepared.",
                            es: "No fue posible preparar los datos de compatibilidad."
                        ))
                }
            }
        }
    }

    /// Lara applies its signed profile before native entry. Verify that same
    /// live session, then finish VFS before opening sandbox access.
    private func resolvePreparedEngineCompatibility() {
        guard prepareAdmission.canStartFullPrepare,
              mgr.preparedEngineIdentifier == prepareAdmission.route?.engineID else {
            failUnavailableCompatibilityPipeline()
            return
        }
        state = .preparing(EagleLocalization.text(
            en: "Verifying compatibility data",
            es: "Verificando los datos de compatibilidad"
        ), nil)
        mgr.resolveEngineCompatibility { verified in
            guard verified else {
                state = .failed(EagleLocalization.text(
                    en: "The selected engine could not verify its compatibility data.",
                    es: "El motor seleccionado no pudo verificar sus datos de compatibilidad."
                ))
                return
            }
            state = .preparing(EagleLocalization.text(
                en: "Preparing file access",
                es: "Preparando el acceso a archivos"
            ), nil)
            mgr.vfsinit { ready in
                guard ready else {
                    state = .failed(EagleLocalization.text(
                        en: "File access could not be verified. The device is not fully prepared.",
                        es: "No se pudo verificar el acceso a archivos. La preparación no está completa."
                    ))
                    return
                }
                openSandbox()
            }
        }
    }

    private func openSandbox(cacheReservation: UUID? = nil) {
        state = .preparing(EagleLocalization.text(
            en: "Opening temporary access",
            es: "Abriendo acceso temporal"
        ), nil)
        mgr.sbxescape(cacheReservation: cacheReservation) { success in
            if success {
                state = .ready
                if prepareRequest.isActive { onReady?() }
            } else {
                state = .failed(EagleLocalization.text(
                    en: "Temporary access could not be started.",
                    es: "El acceso temporal no pudo iniciarse."
                ))
            }
        }
    }
}

/// Prepare's icon tile. Green rises inside it with the progress (the same level the button shows),
/// it breathes while working, takes the tap's impulse as a small jump, unlocks into a check when full
/// and throws a ring of light at that moment.
private struct EagleAccessTile: View {
    let busy: Bool
    let finishing: Bool
    let burst: Bool
    let level: Double
    let kick: Bool

    var body: some View {
        // 60 fps while preparing (a small tile, cheap to draw): the liquid's wave stepped at 30.
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !busy)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let breath = busy ? (sin(t * 2.6) + 1) / 2 : 0
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.green.opacity(0.14))
                EagleLiquid(level: finishing ? 1 : level, phase: busy ? t * 3.2 : 0, wave: busy ? 2 : 0)
                    .fill(Color.green.opacity(finishing ? 0.3 : 0.24))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .animation(.spring(response: 0.6, dampingFraction: 0.85), value: level)
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.green.opacity(0.45 * (1 - breath)), lineWidth: 1.5)
                    .scaleEffect(1 + 0.22 * breath)
                    .opacity(busy ? 1 : 0)
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.green.opacity(burst ? 0 : 0.6), lineWidth: 2)
                    .scaleEffect(burst ? 1.9 : 1)
                    .opacity(finishing ? 1 : 0)
                ZStack {
                    EagleOptionGlyph(icon: .lock, side: 25).opacity(finishing ? 0 : 1)
                    EagleOptionGlyph(icon: .unlocked, side: 25).opacity(finishing ? 1 : 0)
                }
                .foregroundStyle(.green)
                .scaleEffect((finishing ? 1.08 : 1) + 0.05 * breath)
                .animation(.spring(response: 0.38, dampingFraction: 0.5), value: finishing)
            }
            .frame(width: 42, height: 42)
            .scaleEffect(kick ? 1.14 : 1)
        }
    }
}

/// Liquid surface for the tile: fills from the bottom to `level`, with a gentle wave on top.
private struct EagleLiquid: Shape {
    var level: Double
    var phase: Double
    var wave: Double

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let top = rect.maxY - rect.height * CGFloat(min(max(level, 0), 1))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        let steps = 24
        for i in 0...steps {
            let x = rect.minX + rect.width * CGFloat(i) / CGFloat(steps)
            let y = top + CGFloat(wave * sin(phase + Double(i) / Double(steps) * .pi * 2))
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The Prepare button's face, monochrome with the system appearance: white with black text in dark
/// mode, black with white text in light mode. Once tapped it becomes the progress: the fill grows from
/// the left with the percentage. The title takes the contrasting
/// colour over the fill and over the track, so the fill reads through it.
private struct EaglePrepareButtonLabel: View {
    let title: String
    let progress: Double?
    let busy: Bool
    let finishing: Bool
    let rippleOrigin: CGPoint?
    let rippleKey: Int
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @State private var rippleScale: CGFloat = 0

    /// One motion for the fill and the text cut that follows it, so they always move together.
    private static let fillAnimation = Animation.spring(response: 0.6, dampingFraction: 0.92)

    private var dark: Bool { colorScheme == .dark }
    /// Button and fill colour: white on a dark system, black on a light one.
    private var fill: Color { dark ? .white : .black }
    private var onFill: Color { dark ? .black : .white }
    private var track: Color { dark ? Color(white: 0.23) : Color(white: 0.86) }
    private var onTrack: Color { dark ? .white : .black }
    @State private var rippleOpacity: Double = 0

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let filled = busy ? width * CGFloat(progress ?? 0) : width
            ZStack(alignment: .leading) {
                Capsule().fill(busy ? track : fill)
                // The fill is a straight-edged level inside the rounded track (the track's own corners
                // round it on the left), exactly the shape the inverse text below is cut with, so the
                // text never sits white on white and a small value never turns into a round blob.
                if busy {
                    Rectangle().fill(fill)
                        .frame(width: filled)
                        .animation(Self.fillAnimation, value: filled)
                }
                if let rippleOrigin {
                    Circle()
                        .fill(dark ? Color.black.opacity(0.16) : Color.white.opacity(0.32))
                        .frame(width: width * 2.2, height: width * 2.2)
                        .scaleEffect(rippleScale)
                        .opacity(rippleOpacity)
                        .position(rippleOrigin)
                }
                face(onTrack)
                face(onFill)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: filled)
                            .animation(Self.fillAnimation, value: filled)
                    }
            }
            .clipShape(Capsule())
        }
        .frame(height: 52)
        .opacity(!isEnabled && !busy && !finishing ? 0.45 : 1)
        .onChange(of: rippleKey) { _ in
            rippleScale = 0.04
            rippleOpacity = 1
            withAnimation(.easeOut(duration: 0.6)) {
                rippleScale = 1
                rippleOpacity = 0
            }
        }
    }

    private func face(_ color: Color) -> some View {
        HStack(spacing: 6) {
            if finishing {
                Image(systemName: "checkmark")
                    .transition(.scale.combined(with: .opacity))
            }
            // A new title slides in from below as the old one leaves upward, never overlapping.
            Text(title)
                .id(title)
                .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                        removal: .move(edge: .top).combined(with: .opacity)))
            if busy, let progress {
                Text("\(Int((progress * 100).rounded()))%")
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.default, value: Int((progress * 100).rounded()))
            }
        }
        .font(.headline)
        .foregroundStyle(color)
        .frame(maxWidth: .infinity)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: title)
    }
}

/// Touch-down reaction: the button gives under the finger and brightens, with a soft haptic,
/// before the release fires the action.
private struct EaglePrepareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        EaglePrepareButtonPress(configuration: configuration)
    }
}

private struct EaglePrepareButtonPress: View {
    let configuration: ButtonStyle.Configuration

    var body: some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.955 : 1)
            .brightness(configuration.isPressed ? 0.07 : 0)
            .animation(.spring(response: 0.26, dampingFraction: 0.6), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { pressed in
                if pressed { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7) }
            }
    }
}
