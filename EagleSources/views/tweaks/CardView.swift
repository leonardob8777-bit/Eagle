//
//  CardView.swift
//  Eagle
//
//  Created by ruter on 29.03.26.
//

import SwiftUI
import PDFKit
import PhotosUI
import UniformTypeIdentifiers

enum replaceoption: String, CaseIterable, Identifiable {
    case photos = "Fotos"
    case files = "Archivos"
    
    var id: String { self.rawValue }
}

private struct CardPickedImage {
    let id = UUID()
    let requestID: UUID
    let result: EagleWalletCardImportReader.Result
}

struct CardView: View {
    @ObservedObject private var access = EagleWalletCardAccess.live
    @ObservedObject private var hotd0gState = EagleHotd0gAccessState.shared
    private var fileAccess: EagleWalletCardFileAccess { access.files }
    private var backupService: EagleWalletCardBackupService { .init(files: fileAccess) }
    private var themeSelection: EagleWalletThemeSelection { .init() }
    @State private var cards: [carditem] = []
    @State private var cardScanStatus: EagleWalletCardScanResult.Status = .unknownLayout
    @State private var status: String?
    @State private var working = false
    @State private var cardScanID = UUID()
    @State private var cardsProviderIdentity: EagleWalletCardProviderIdentity?
    @State private var showimgpicker = false
    @State private var showdocpicker = false
    @State private var pendingcard: carditem?
    @State private var imageRequestID: UUID?
    @State private var imageProviderIdentity: EagleWalletCardProviderIdentity?
    @State private var pickedImage: CardPickedImage?
    @State private var shownumbereditor = false
    @State private var cardnuminput = ""
    @State private var currentcardnum = ""
    @State private var pendingnumcard: carditem?
    @State private var pendingrestorecard: carditem?
    @State private var gallerySession: GallerySession?
    @State private var themeAwaitingCard: EagleWalletTheme?
    @State private var showCardChooser = false
    @State private var activeThemeIDs: Set<String> = []
    @State private var hotd0gArtwork: [String: Data] = [:]
    @State private var hotd0gEndings: [String: String] = [:]
    @State private var hotd0gArtworkBackups: Set<String> = []
    @State private var hotd0gDocumentBackups: Set<String> = []
    @State private var promptforrespring = false
    @State private var artworkProbeRequestID = UUID()
    @State private var artworkProbeCardID: String?
    @State private var artworkProbePath: String?
    @State private var artworkProbeChecking = false
    @State private var artworkWritableCardID: String?
    @State private var pendingArtworkAction: PendingArtworkAction?

    private typealias carditem = EagleWalletCard

    private struct GallerySession: Identifiable {
        let id = UUID()
        let card: carditem?
        let initialThemeID: String?
    }

    private enum PendingArtworkAction {
        case chooseImage(carditem, replaceoption)
        case applyTheme(EagleWalletTheme, carditem)
        case applyImage(carditem, Data)
    }

    private struct cardrow: View {
        let card: carditem
        let ending: String?
        let canMutate: Bool
        let onreplace: (carditem, replaceoption) -> Void
        let onrestore: (carditem) -> Void
        let oneditnum: (carditem) -> Void
        let ongallery: (carditem) -> Void
        let previewimg: (carditem) -> UIImage?

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                EagleCardArtPreview(image: previewimg(card))

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(EagleLocalization.text(en: "Wallet card", es: "Tarjeta de Wallet"))
                            .font(.headline)
                        Text(ending.map { "•••• \($0)" }
                            ?? EagleLocalization.text(en: "No ending shown", es: "Sin terminación visible"))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .eagleBackdropText()

                    Spacer(minLength: 8)

                    Menu {
                        Button {
                            oneditnum(card)
                        } label: {
                            Label(EagleLocalization.text(en: "Edit card ending", es: "Editar terminación"), systemImage: "number")
                        }

                        Button(role: .destructive) {
                            onrestore(card)
                        } label: {
                            Label(EagleLocalization.text(en: "Restore saved card design", es: "Restaurar diseño guardado de la tarjeta"), systemImage: "arrow.uturn.backward")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
                            .overlay { Circle().strokeBorder(Color.primary.opacity(0.07), lineWidth: 1) }
                    }
                    .accessibilityLabel(EagleLocalization.text(en: "More options", es: "Más opciones"))
                    .disabled(!canMutate)
                }
                .padding(.horizontal, 4)

                Button {
                    ongallery(card)
                } label: {
                    Label(EagleLocalization.text(en: "Explore card themes", es: "Explorar temas de tarjeta"),
                          systemImage: "square.grid.2x2")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                }
                .buttonStyle(CardSecondaryButtonStyle())

                Menu {
                    Button {
                        onreplace(card, .photos)
                    } label: {
                        Label(EagleLocalization.text(en: "Choose from Photos", es: "Elegir de Fotos"), systemImage: "photo.on.rectangle")
                    }

                    Button {
                        onreplace(card, .files)
                    } label: {
                        Label(EagleLocalization.text(en: "Choose from Files", es: "Elegir de Archivos"), systemImage: "folder")
                    }
                } label: {
                    Text(EagleLocalization.text(en: "Change design", es: "Cambiar diseño"))
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                }
                .buttonStyle(CardProminentButtonStyle())
                .disabled(!canMutate)
            }
        }
    }

    // Use a paired dynamic fill and foreground so the light button always has
    // dark text, including when the app's accent itself resolves to white.
    private struct CardProminentButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(EagleVisualTheme.actionText)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(EagleVisualTheme.actionFill)
                        .opacity(configuration.isPressed ? 0.85 : 1)
                )
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.spring(response: 0.28, dampingFraction: 0.72), value: configuration.isPressed)
        }
    }

    // Acción secundaria: relleno translúcido neutro y misma escala al presionar.
    private struct CardSecondaryButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(.primary)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(uiColor: .tertiarySystemFill))
                        .opacity(configuration.isPressed ? 0.7 : 1)
                )
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.spring(response: 0.28, dampingFraction: 0.72), value: configuration.isPressed)
        }
    }
    
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                CardThemeShowcase(
                    activeThemeIDs: activeThemeIDs,
                    onSelect: { theme in
                        gallerySession = GallerySession(card: nil, initialThemeID: theme.id)
                    },
                    onSeeAll: {
                        gallerySession = GallerySession(card: nil, initialThemeID: nil)
                    }
                )

                if !access.canMutate {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(access.providerIdentifier == "darksword"
                             ? EagleLocalization.text(
                                en: "Preview any theme now. Applying one to a Wallet card needs Prepare first.",
                                es: "Puedes ver cualquier tema ahora. Para aplicarlo a una tarjeta de Wallet, primero hace falta Prepare."
                             ) : EagleLocalization.text(
                                en: "Preview themes now. Set up file access in Compatibility; Card will verify the exact Wallet files before Apply.",
                                es: "Previsualiza los temas. Configura el acceso a archivos en Compatibilidad; Card verificará los archivos exactos de Wallet antes de Aplicar."
                             ))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .eagleBackdropText()
                        if access.providerIdentifier == "darksword" {
                            EagleAccessView(compact: true)
                        }
                    }
                }

                if access.canDiscover && working {
                    HStack(spacing: 12) {
                        EagleMarkSpinner(size: 20, color: .secondary)
                        Text(EagleLocalization.text(en: "Looking for cards…", es: "Buscando tarjetas…"))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .eagleHeaderCard()
                } else if access.canDiscover && cards.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: cardScanStatus == .unreadable ? "lock.slash" : "creditcard")
                            .font(.system(size: 30, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(emptyCardTitle)
                            .font(.headline)
                        Text(emptyCardDetail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button(EagleLocalization.text(en: "Search again", es: "Buscar de nuevo")) {
                            refresh()
                        }
                        .buttonStyle(EagleSecondaryButtonStyle())
                        .padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .eagleHeaderCard()
                } else if access.admitsDiscovery(cardsProviderIdentity) {
                    ForEach(cards) { card in
                        cardrow(
                            card: card,
                            ending: readcardnum(for: card).flatMap { $0.isEmpty ? nil : $0 },
                            canMutate: access.canMutate,
                            onreplace: { card, option in
                                beginArtworkProbe(for: card, action: .chooseImage(card, option))
                            },
                            onrestore: { card in
                                guard access.canMutate else { return }
                                pendingrestorecard = card
                                restoreimg(card: card)
                            },
                            oneditnum: { card in
                                guard access.canMutate else { return }
                                pendingnumcard = card
                                currentcardnum = readcardnum(for: card) ?? ""
                                cardnuminput = currentcardnum
                                shownumbereditor = true
                            },
                            ongallery: { card in
                                beginArtworkProbe(for: card)
                                gallerySession = GallerySession(card: card, initialThemeID: nil)
                            },
                            previewimg: previewimg
                        )
                    }
                }

                // Credit for the original idea, kept small at the end.
                Link(destination: URL(string: "https://github.com/drkm9743")!) {
                    Text(EagleLocalization.text(en: "Original idea by drkm9743", es: "Idea original de drkm9743"))
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .eagleBackdropText()
                .opacity(0.6)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 32)
        }
        .eagleScreenBackdrop()
        .navigationTitle(EagleLocalization.text(en: "Card", es: "Tarjeta"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    refresh()
                } label: {
                    if working {
                        EagleMarkSpinner(size: 18)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(working || !access.canDiscover)
                .accessibilityLabel(EagleLocalization.text(en: "Search for cards", es: "Buscar tarjetas"))
            }
        }
        .alert(EagleLocalization.text(en: "Card", es: "Tarjeta"), isPresented: Binding(
            get: { status != nil },
            set: { presented in
                if !presented {
                    status = nil
                    promptforrespring = false
                }
            }
        )) {
            if promptforrespring {
                Button(EagleLocalization.text(en: "Restart interface", es: "Reiniciar interfaz")) {
                    status = nil
                    promptforrespring = false
                    access.respring()
                }
                Button(EagleLocalization.text(en: "Later", es: "Más tarde"), role: .cancel) {
                    status = nil
                    promptforrespring = false
                }
            } else {
                Button(EagleLocalization.text(en: "OK", es: "Aceptar")) { status = nil }
            }
        } message: {
            Text(status ?? "")
        }
        .alert(EagleLocalization.text(en: "Edit card ending", es: "Editar terminación"), isPresented: $shownumbereditor) {
            TextField(EagleLocalization.text(en: "Ending", es: "Terminación"), text: $cardnuminput)
            Button(EagleLocalization.text(en: "Save", es: "Guardar")) {
                if let card = pendingnumcard {
                    applycardnum(card: card, newsuffix: cardnuminput)
                }
            }
            if let card = pendingnumcard, haspassjsonbackup(card: card) {
                Button(EagleLocalization.text(en: "Restore saved card ending", es: "Restaurar terminación guardada"), role: .destructive) {
                    restorepassjson(card: card)
                }
            }
            Button(EagleLocalization.text(en: "Cancel", es: "Cancelar"), role: .cancel) {}
        } message: {
            Text(currentcardnum.isEmpty
                ? EagleLocalization.text(en: "Current ending: none", es: "Terminación actual: ninguna")
                : EagleLocalization.text(en: "Current ending: \(currentcardnum)", es: "Terminación actual: \(currentcardnum)"))
        }
        .sheet(isPresented: $showimgpicker) {
            CardPhotoPicker(requestID: imageRequestID ?? UUID(), selection: $pickedImage)
        }
        .sheet(isPresented: $showdocpicker) {
            CardImageDocumentPicker(requestID: imageRequestID ?? UUID(), selection: $pickedImage)
        }
        .sheet(item: $gallerySession, onDismiss: {
            presentPendingThemeIfReady()
        }) { session in
            if let card = session.card {
                CardThemeGalleryView(
                    currentImage: previewimg(for: card),
                    activeThemeID: themeSelection.activeThemeID(
                        for: card,
                        currentArtwork: access.providerIdentifier == "hotd0g-card"
                            ? hotd0gArtwork[card.imgpath]
                            : fileAccess.readCompletePreferLocal(
                                path: card.imgpath, maximumSize: 16 * 1024 * 1024
                              )
                    ),
                    hasOriginalBackup: access.providerIdentifier == "hotd0g-card"
                        ? hotd0gArtworkBackups.contains(card.imgpath)
                        : backupService.backupExists(path: access.backupPath(for: card.imgpath)),
                    hasSelectedCard: true,
                    selectedCardApplyReady: artworkApplyReady(for: card),
                    selectedCardApplyChecking: artworkProbeChecking,
                    initialThemeID: session.initialThemeID,
                    onApply: { theme in applyTheme(theme, to: card) },
                    onCheckSelectedCard: { beginArtworkProbe(for: card) },
                    onRestoreOriginal: { restoreimg(card: card) }
                )
            } else {
                CardThemeGalleryView(
                    currentImage: cards.count == 1 ? previewimg(for: cards[0]) : nil,
                    activeThemeID: themeSelection.activeThemeID(forOnlyCardIn: cards) { card in
                        access.providerIdentifier == "hotd0g-card"
                            ? hotd0gArtwork[card.imgpath]
                            : fileAccess.readCompletePreferLocal(
                                path: card.imgpath, maximumSize: 16 * 1024 * 1024
                              )
                    },
                    hasOriginalBackup: false,
                    hasSelectedCard: false,
                    selectedCardApplyReady: false,
                    selectedCardApplyChecking: false,
                    initialThemeID: session.initialThemeID,
                    // Wait for this sheet to finish closing before applying or
                    // presenting the card chooser.
                    onApply: { theme in themeAwaitingCard = theme },
                    onCheckSelectedCard: {},
                    onRestoreOriginal: {}
                )
            }
        }
        .confirmationDialog(
            EagleLocalization.text(en: "Choose a card", es: "Elige una tarjeta"),
            isPresented: $showCardChooser,
            titleVisibility: .visible
        ) {
            ForEach(Array(cards.enumerated()), id: \.element.id) { entry in
                let card = entry.element
                let description = readcardnum(for: card).flatMap { $0.isEmpty ? nil : "•••• \($0)" }
                    ?? EagleLocalization.text(en: "Wallet card", es: "Tarjeta de Wallet")
                Button("\(entry.offset + 1). \(description)") {
                    if let theme = themeAwaitingCard {
                        beginArtworkProbe(for: card, action: .applyTheme(theme, card))
                    }
                    themeAwaitingCard = nil
                }
            }
            Button(EagleLocalization.text(en: "Cancel", es: "Cancelar"), role: .cancel) {
                themeAwaitingCard = nil
            }
        } message: {
            Text(EagleLocalization.text(en: "Which card should use this theme?", es: "¿Qué tarjeta usará este tema?"))
        }
        .onChange(of: pickedImage?.id) { _ in
            guard let received = pickedImage else { return }
            pickedImage = nil
            guard access.admitsMutation(imageProviderIdentity),
                  access.admitsMutation(cardsProviderIdentity) else {
                pendingcard = nil
                imageRequestID = nil
                imageProviderIdentity = nil
                status = EagleLocalization.text(
                    en: "Card access changed. Search for cards again before applying.",
                    es: "Cambió el acceso a la tarjeta. Busca tarjetas de nuevo antes de aplicar."
                )
                return
            }
            let admission = EagleWalletCardPickerAdmission.evaluate(
                receivedRequestID: received.requestID,
                activeRequestID: imageRequestID,
                selected: pendingcard,
                current: cards,
                sandboxReady: access.canMutate
            )
            guard admission != .stale else { return }
            let card = pendingcard
            pendingcard = nil
            imageRequestID = nil
            imageProviderIdentity = nil
            guard admission == .ready, let card else {
                status = EagleLocalization.text(
                    en: "Card access changed. Search for cards again before applying.",
                    es: "Cambió el acceso a la tarjeta. Busca tarjetas de nuevo antes de aplicar."
                )
                return
            }
            switch received.result {
            case .loaded(let data):
                if artworkApplyReady(for: card) {
                    applyreplace(card: card, imgdata: data)
                } else {
                    // The picker may return after a refresh invalidated its
                    // preflight. Keep the bounded image until this exact card
                    // passes a new read-only check.
                    beginArtworkProbe(for: card, action: .applyImage(card, data))
                }
            case .tooLarge:
                status = EagleLocalization.text(
                    en: "The selected image exceeds Card's size limits. No card was changed.",
                    es: "La imagen seleccionada supera los límites de tamaño de Card. No se cambió la tarjeta."
                )
            case .unreadable:
                status = EagleLocalization.text(
                    en: "The selected image could not be read. No card was changed.",
                    es: "No se pudo leer la imagen seleccionada. No se cambió la tarjeta."
                )
            }
        }
        .onAppear {
            access.refreshProbeIfNeeded()
            if access.canDiscover {
                refresh()
            }
        }
        .onChange(of: hotd0gState.generation) { _ in
            access.refreshProbeIfNeeded()
        }
        .onChange(of: access.canDiscover) { ready in
            if ready {
                refresh()
            } else {
                invalidateCardContext()
            }
        }
        .onChange(of: access.providerIdentity) { _ in
            invalidateCardContext()
            if access.canDiscover { refresh() }
        }
        .onChange(of: access.canMutate) { ready in
            if !ready {
                cancelArtworkProbe()
                imageRequestID = nil
                imageProviderIdentity = nil
                pendingcard = nil
                pendingnumcard = nil
                pendingrestorecard = nil
                themeAwaitingCard = nil
                showCardChooser = false
                shownumbereditor = false
            }
        }
    }

    private func invalidateCardContext() {
        // A scan or picker from an old provider session must not revive an
        // artwork path even when both readiness flags remain true.
        cancelArtworkProbe()
        cardScanID = UUID()
        cardsProviderIdentity = nil
        cards = []
        cardScanStatus = .unknownLayout
        activeThemeIDs = []
        hotd0gArtwork = [:]
        hotd0gEndings = [:]
        hotd0gArtworkBackups = []
        hotd0gDocumentBackups = []
        working = false
        imageRequestID = nil
        imageProviderIdentity = nil
        pendingcard = nil
        pendingnumcard = nil
        pendingrestorecard = nil
        themeAwaitingCard = nil
        showCardChooser = false
        shownumbereditor = false
    }

    private func canMutateCard(_ card: carditem) -> Bool {
        guard access.admitsMutation(cardsProviderIdentity),
              EagleWalletCardMutationAdmission.allows(
            selected: card, current: cards, sandboxReady: access.canMutate
        ) else {
            promptforrespring = false
            status = EagleLocalization.text(
                en: "Card access changed. Search for cards again before applying.",
                es: "Cambió el acceso a la tarjeta. Busca tarjetas de nuevo antes de aplicar."
            )
            return false
        }
        return true
    }

    private func artworkApplyReady(for card: carditem) -> Bool {
        access.canOverwriteArtwork == nil ||
            (!artworkProbeChecking && artworkWritableCardID == card.id &&
             artworkProbeCardID == card.id && artworkProbePath == card.imgpath)
    }

    private func canApplyArtworkCard(_ card: carditem) -> Bool {
        guard canMutateCard(card) else { return false }
        guard artworkApplyReady(for: card) else {
            status = EagleLocalization.text(
                en: "Check write access for this card before applying its design. No card was changed.",
                es: "Comprueba el permiso de escritura de esta tarjeta antes de aplicar su diseño. No se cambió ninguna tarjeta."
            )
            return false
        }
        return true
    }

    private func cancelArtworkProbe() {
        artworkProbeRequestID = UUID()
        artworkProbeCardID = nil
        artworkProbePath = nil
        artworkProbeChecking = false
        artworkWritableCardID = nil
        pendingArtworkAction = nil
    }

    private func beginArtworkProbe(
        for card: carditem, action: PendingArtworkAction? = nil
    ) {
        guard canMutateCard(card) else { return }
        cancelArtworkProbe()
        let requestID = artworkProbeRequestID
        let providerIdentity = access.providerIdentity
        artworkProbeCardID = card.id
        artworkProbePath = card.imgpath
        pendingArtworkAction = action
        guard let canOverwrite = access.canOverwriteArtwork else {
            artworkWritableCardID = card.id
            performPendingArtworkAction()
            return
        }
        artworkProbeChecking = true
        DispatchQueue.global(qos: .userInitiated).async {
            let writable = canOverwrite(card.imgpath)
            DispatchQueue.main.async {
                guard self.artworkProbeRequestID == requestID,
                      self.artworkProbeCardID == card.id,
                      self.artworkProbePath == card.imgpath,
                      self.access.admitsMutation(providerIdentity),
                      self.cardsProviderIdentity == providerIdentity,
                      EagleWalletCardMutationAdmission.allows(
                        selected: card, current: self.cards,
                        sandboxReady: self.access.canMutate
                      ) else { return }
                self.artworkProbeChecking = false
                self.artworkWritableCardID = writable ? card.id : nil
                if writable {
                    self.performPendingArtworkAction()
                } else if self.pendingArtworkAction != nil {
                    self.pendingArtworkAction = nil
                    self.status = EagleLocalization.text(
                        en: "This card's design file is not writable. No card was changed.",
                        es: "No se puede escribir el diseño de esta tarjeta. No se cambió ninguna tarjeta."
                    )
                }
            }
        }
    }

    private func performPendingArtworkAction() {
        guard let action = pendingArtworkAction else { return }
        pendingArtworkAction = nil
        switch action {
        case .chooseImage(let card, let option):
            pendingcard = card
            imageRequestID = UUID()
            imageProviderIdentity = access.providerIdentity
            switch option {
            case .photos: showimgpicker = true
            case .files: showdocpicker = true
            }
        case .applyTheme(let theme, let card):
            applyTheme(theme, to: card)
        case .applyImage(let card, let data):
            applyreplace(card: card, imgdata: data)
        }
    }

    private func refresh() {
        guard !working, access.canDiscover else { return }
        cancelArtworkProbe()
        let requestID = UUID()
        let providerIdentity = access.providerIdentity
        let scanCards = access.scanCards
        let useHotd0g = access.providerIdentifier == "hotd0g-card"
        let files = fileAccess
        cardScanID = requestID
        working = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = scanCards()
            var artwork: [String: Data] = [:]
            var endings: [String: String] = [:]
            var artworkBackups: Set<String> = []
            var documentBackups: Set<String> = []
            if useHotd0g {
                var totalArtworkBytes = 0
                var totalDocumentBytes = 0
                for card in result.cards.prefix(128) {
                    let artworkSize = files.vfsFileSize(card.imgpath)
                    if artworkSize > 0,
                       artworkSize <= Int64(32 * 1024 * 1024 - totalArtworkBytes),
                       artworkSize <= 16 * 1024 * 1024,
                       let data = files.readCompletePreferLocal(
                        path: card.imgpath, maximumSize: 16 * 1024 * 1024
                       ) {
                        artwork[card.imgpath] = data
                        totalArtworkBytes += data.count
                    }
                    let document = card.dirpath + "/pass.json"
                    let documentSize = files.vfsFileSize(document)
                    if documentSize > 0,
                       documentSize <= Int64(8 * 1024 * 1024 - totalDocumentBytes),
                       documentSize <= 512 * 1024,
                       let data = files.readCompletePreferLocal(
                        path: document, maximumSize: 512 * 1024
                       ) {
                        totalDocumentBytes += data.count
                        if let ending = EagleWalletPassDocument(data: data)?.suffix {
                            endings[card.dirpath] = ending
                        }
                    }
                    if EagleHotd0gWalletCardProvider.hasPossibleBackup(
                        for: card.imgpath, files: files
                    ) {
                        artworkBackups.insert(card.imgpath)
                    }
                    if EagleHotd0gWalletCardProvider.hasPossibleBackup(
                        for: document, files: files
                    ) {
                        documentBackups.insert(card.dirpath)
                    }
                }
            }
            DispatchQueue.main.async {
                guard self.access.admitsDiscovery(providerIdentity),
                      EagleWalletCardScanAdmission.accepts(
                    receivedRequestID: requestID, activeRequestID: self.cardScanID,
                    sandboxReady: self.access.canDiscover
                ) else {
                    if self.cardScanID == requestID { self.working = false }
                    return
                }
                self.cards = result.cards
                self.hotd0gArtwork = artwork
                self.hotd0gEndings = endings
                self.hotd0gArtworkBackups = artworkBackups
                self.hotd0gDocumentBackups = documentBackups
                self.cardsProviderIdentity = providerIdentity
                self.cardScanStatus = result.status
                self.working = false
                self.updateActiveThemes()
                if self.themeAwaitingCard != nil, !self.showCardChooser {
                    self.presentPendingThemeIfReady()
                }
            }
        }
    }

    private func applyTheme(_ theme: EagleWalletTheme, to card: carditem) {
        guard canApplyArtworkCard(card) else { return }
        guard let data = EagleWalletThemeArtwork.applicationData(for: theme) else {
            status = EagleLocalization.text(
                en: "The design could not be prepared.",
                es: "No se pudo preparar el diseño."
            )
            return
        }
        applyreplace(card: card, imgdata: data, themeID: theme.id)
    }

    private func applyThemeToChosenCard(_ theme: EagleWalletTheme) {
        guard access.admitsMutation(cardsProviderIdentity) else {
            themeAwaitingCard = nil
            status = EagleLocalization.text(
                en: "Card access changed. Search for cards again before applying.",
                es: "Cambió el acceso a la tarjeta. Busca tarjetas de nuevo antes de aplicar."
            )
            return
        }
        if working {
            themeAwaitingCard = theme
            return
        }
        switch cards.count {
        case 0:
            themeAwaitingCard = nil
            status = EagleLocalization.text(
                en: "No compatible Wallet card was found. No card was changed.",
                es: "No se encontró una tarjeta de Wallet compatible. No se cambió ninguna tarjeta."
            )
        case 1:
            themeAwaitingCard = nil
            beginArtworkProbe(for: cards[0], action: .applyTheme(theme, cards[0]))
        default:
            themeAwaitingCard = theme
            // The chooser opens from sheet onDismiss, after the gallery is gone.
        }
    }

    private func presentPendingThemeIfReady() {
        guard let theme = themeAwaitingCard, !working else { return }
        if access.canMutate && cards.count > 1 {
            showCardChooser = true
        } else {
            applyThemeToChosenCard(theme)
        }
    }

    private func updateActiveThemes() {
        guard access.admitsDiscovery(cardsProviderIdentity) else {
            activeThemeIDs = []
            return
        }
        activeThemeIDs = Set(cards.compactMap { card in
            themeSelection.activeThemeID(
                for: card,
                currentArtwork: access.providerIdentifier == "hotd0g-card"
                    ? hotd0gArtwork[card.imgpath]
                    : fileAccess.readCompletePreferLocal(path: card.imgpath, maximumSize: 16 * 1024 * 1024)
            )
        })
    }

    private var emptyCardTitle: String {
        switch cardScanStatus {
        case .found, .emptyVerified:
            return EagleLocalization.text(en: "No compatible card artwork found", es: "No se encontraron diseños de tarjeta compatibles")
        case .unreadable:
            return EagleLocalization.text(en: "Could not read Wallet cards", es: "No se pudieron leer las tarjetas de Wallet")
        case .unknownLayout:
            return EagleLocalization.text(en: "Wallet layout not recognized", es: "No se reconoce la estructura de Wallet")
        }
    }

    private var emptyCardDetail: String {
        switch cardScanStatus {
        case .found, .emptyVerified:
            return EagleLocalization.text(
                en: "Eagle read the known Wallet folders but found no compatible card artwork. Add a compatible card, then search again.",
                es: "Eagle leyó las carpetas conocidas de Wallet, pero no encontró diseños de tarjeta compatibles. Agrega una tarjeta compatible y vuelve a buscar."
            )
        case .unreadable:
            return EagleLocalization.text(
                en: "Eagle could not inspect one or more Wallet folders. Check access and search again. No card was changed.",
                es: "Eagle no pudo leer una o más carpetas de Wallet. Comprueba el acceso y vuelve a buscar. No se cambió ninguna tarjeta."
            )
        case .unknownLayout:
            return EagleLocalization.text(
                en: "Eagle did not find a supported card folder in this Wallet layout. No card was changed.",
                es: "Eagle no encontró una carpeta de tarjetas compatible en esta estructura de Wallet. No se cambió ninguna tarjeta."
            )
        }
    }

    private func previewimg(for card: carditem) -> UIImage? {
        if access.providerIdentifier == "hotd0g-card" {
            guard let data = hotd0gArtwork[card.imgpath],
                  let image = EagleWalletCardArtworkDecoder.decode(data, maximumDimension: 640) else {
                return nil
            }
            return UIImage(cgImage: image)
        }
        let lower = card.bgfilename.lowercased()
        if lower.hasSuffix(".pdf") {
            // PDFKit otherwise opens and parses an unbounded Wallet file on the
            // main actor. Use the same complete, capped read as Card writes.
            if let data = fileAccess.readCompletePreferLocal(
                path: card.imgpath, maximumSize: 16 * 1024 * 1024
            ), let doc = PDFDocument(data: data),
               let page = doc.page(at: 0) {
                return page.thumbnail(of: CGSize(width: 640, height: 400), for: .cropBox)
            }
            return nil
        } else if let image = EagleWalletCardArtworkDecoder.previewFile(
            URL(fileURLWithPath: card.imgpath)
        ) {
            return UIImage(cgImage: image)
        }

        if let data = fileAccess.readVFS(path: card.imgpath, maximumSize: 8 * 1024 * 1024) {
            if let image = EagleWalletCardArtworkDecoder.decode(
                data, maximumDimension: 640
            ) {
                return UIImage(cgImage: image)
            }
        }
        return nil
    }

    private func applyreplace(card: carditem, imgdata: Data, themeID: String? = nil) {
        guard canApplyArtworkCard(card) else { return }
        guard let cardToken = EagleWalletCardOperationGate.shared.begin() else {
            promptforrespring = false
            status = EagleWalletCardOperationGate.busyMessage
            return
        }
        var handedToWorker = false
        defer { if !handedToWorker { EagleWalletCardOperationGate.shared.end(cardToken) } }
        guard let decoded = EagleWalletCardArtworkDecoder.decode(imgdata) else {
            status = EagleLocalization.text(en: "That image could not be read.", es: "No se pudo leer esa imagen.")
            return
        }
        let image = UIImage(cgImage: decoded)

        let lower = card.bgfilename.lowercased()
        var payload: Data?
        if lower.hasSuffix(".png") {
            payload = image.pngData()
        } else if lower.hasSuffix(".pdf") {
            let pdf = PDFDocument()
            if let page = PDFPage(image: image) {
                pdf.insert(page, at: 0)
                payload = pdf.dataRepresentation()
            }
        } else {
            payload = image.pngData()
        }

        guard let data = payload else {
            status = EagleLocalization.text(en: "The image could not be prepared.", es: "No se pudo preparar la imagen.")
            return
        }
        guard EagleWalletCardArtworkDecoder.acceptsEncodedArtwork(data) else {
            status = EagleLocalization.text(
                en: "The prepared card design exceeds the 16 MB limit. No card was changed.",
                es: "El diseño preparado supera el límite de 16 MB. No se cambió la tarjeta."
            )
            return
        }
        if access.providerIdentifier == "hotd0g-card" {
            handedToWorker = true
            applyHotd0gArtwork(card: card, data: data, themeID: themeID, token: cardToken)
            return
        }

        guard let previous = fileAccess.readCompletePreferLocal(
            path: card.imgpath, maximumSize: 16 * 1024 * 1024
        ) else {
            status = EagleLocalization.text(
                en: "The current card design could not be read. No changes were made.",
                es: "No se pudo leer el diseño actual de la tarjeta. No se realizó ningún cambio."
            )
            return
        }
        guard backupifneeded(card: card) else {
            promptforrespring = false
            status = EagleLocalization.text(
                en: "The card design backup could not be saved or verified. No changes were made.",
                es: "No se pudo guardar o verificar la copia del diseño de la tarjeta. No se realizó ningún cambio."
            )
            return
        }
        let writeAccepted = fileAccess.writePreferLocal(path: card.imgpath, data: data)
        let observed = fileAccess.readCompletePreferLocal(
            path: card.imgpath, maximumSize: 16 * 1024 * 1024
        )
        if writeAccepted && observed == data {
            if let themeID { themeSelection.markApplied(themeID, to: card, artwork: data) }
            else { themeSelection.clearActive(for: card) }
            updateActiveThemes()
            clearcache(for: card)
            promptforrespring = true
            status = EagleLocalization.text(en: "The card was updated. Restart the interface now?", es: "La tarjeta se actualizó. ¿Quieres reiniciar la interfaz ahora?")
        } else if observed != previous {
            // Restore this card's immediately previous artwork, which may be a
            // user's custom design rather than the first-copy original backup.
            let rollbackAccepted = fileAccess.writePreferLocal(path: card.imgpath, data: previous)
            let restored = fileAccess.readCompletePreferLocal(
                path: card.imgpath, maximumSize: 16 * 1024 * 1024
            ) == previous
            promptforrespring = false
            if rollbackAccepted && restored {
                clearcache(for: card)
                status = EagleLocalization.text(
                    en: "The new design could not be verified. Your previous design was restored.",
                    es: "No se pudo verificar el nuevo diseño. Se restauró tu diseño anterior."
                )
            } else {
                status = EagleLocalization.text(
                    en: "The card may have changed, but recovery could not be verified. The saved backup is kept.",
                    es: "La tarjeta pudo cambiar, pero no se pudo verificar la recuperación. Se conserva la copia guardada."
                )
            }
        } else if observed == previous {
            promptforrespring = false
            status = EagleLocalization.text(
                en: "The new design was not applied. Your previous design is intact.",
                es: "No se aplicó el nuevo diseño. Tu diseño anterior sigue intacto."
            )
        } else {
            promptforrespring = false
            status = EagleLocalization.text(
                en: "The card write could not be verified. The saved backup is kept.",
                es: "No se pudo verificar la escritura de la tarjeta. Se conserva la copia guardada."
            )
        }
    }

    private func backupifneeded(card: carditem) -> Bool {
        backupService.saveIfMissing(
            source: card.imgpath,
            backup: access.backupPath(for: card.imgpath),
            maximumSize: 16 * 1024 * 1024
        ) != .failed
    }

    private func restoreimg(card: carditem) {
        guard canMutateCard(card) else { return }
        guard let cardToken = EagleWalletCardOperationGate.shared.begin() else {
            promptforrespring = false
            status = EagleWalletCardOperationGate.busyMessage
            return
        }
        if access.providerIdentifier == "hotd0g-card" {
            restoreHotd0gArtwork(card: card, token: cardToken)
            return
        }
        defer { EagleWalletCardOperationGate.shared.end(cardToken) }
        let backuppath = access.backupPath(for: card.imgpath)
        guard backupService.backupExists(path: backuppath) else {
            status = EagleLocalization.text(en: "There is no saved design backup for this card yet.", es: "Todavía no existe una copia guardada del diseño de esta tarjeta.")
            return
        }
        guard let data = backupService.readVerifiedBackup(path: backuppath, maximumSize: 16 * 1024 * 1024) else {
            status = EagleLocalization.text(en: "The saved design backup could not be read.", es: "No se pudo leer la copia guardada del diseño.")
            return
        }
        guard let previous = fileAccess.readCompletePreferLocal(
            path: card.imgpath, maximumSize: 16 * 1024 * 1024
        ) else {
            status = EagleLocalization.text(
                en: "The current card design could not be read. No changes were made.",
                es: "No se pudo leer el diseño actual de la tarjeta. No se realizó ningún cambio."
            )
            return
        }
        let writeAccepted = fileAccess.writePreferLocal(path: card.imgpath, data: data)
        let observed = fileAccess.readCompletePreferLocal(
            path: card.imgpath, maximumSize: 16 * 1024 * 1024
        )
        if writeAccepted && observed == data {
            themeSelection.clearActive(for: card)
            updateActiveThemes()
            clearcache(for: card)
            promptforrespring = true
            status = EagleLocalization.text(en: "The saved card design was restored. Restart the interface now?", es: "Se restauró el diseño guardado de la tarjeta. ¿Quieres reiniciar la interfaz ahora?")
        } else if observed != previous {
            let rollbackAccepted = fileAccess.writePreferLocal(path: card.imgpath, data: previous)
            let restored = fileAccess.readCompletePreferLocal(
                path: card.imgpath, maximumSize: 16 * 1024 * 1024
            ) == previous
            promptforrespring = false
            if rollbackAccepted && restored { clearcache(for: card) }
            status = rollbackAccepted && restored
                ? EagleLocalization.text(
                    en: "The saved design could not be verified. Your previous design was restored.",
                    es: "No se pudo verificar el diseño guardado. Se restauró tu diseño anterior."
                )
                : EagleLocalization.text(
                    en: "The saved design could not be verified, and recovery is uncertain. The backup is kept.",
                    es: "No se pudo verificar el diseño guardado y la recuperación es incierta. Se conserva la copia."
                )
        } else {
            promptforrespring = false
            status = EagleLocalization.text(
                en: "The saved design could not be verified after writing. The backup is kept.",
                es: "No se pudo verificar el diseño guardado después de escribirlo. Se conserva la copia."
            )
        }
    }

    private func passjsonpath(for card: carditem) -> String {
        card.dirpath + "/pass.json"
    }

    private func passjsonbackuppath(for card: carditem) -> String {
        access.backupPath(for: passjsonpath(for: card))
    }

    private func haspassjsonbackup(card: carditem) -> Bool {
        if access.providerIdentifier == "hotd0g-card" {
            return hotd0gDocumentBackups.contains(card.dirpath)
        }
        return backupService.backupExists(path: passjsonbackuppath(for: card))
    }

    private func readpassjson(for card: carditem) -> Data? {
        if let data = fileAccess.readCompletePreferLocal(path: passjsonpath(for: card), maximumSize: 512 * 1024) {
            return data
        }
        return nil
    }

    private func writepassjson(
        card: carditem,
        previous: Data,
        desired: Data
    ) -> EagleVerifiedFileTransaction.Outcome {
        let path = passjsonpath(for: card)
        return EagleVerifiedFileTransaction.run(
            previous: previous,
            desired: desired,
            write: { fileAccess.writePreferLocal(path: path, data: $0) },
            read: { fileAccess.readCompletePreferLocal(path: path, maximumSize: 512 * 1024) }
        )
    }

    private func readcardnum(for card: carditem) -> String? {
        if access.providerIdentifier == "hotd0g-card" {
            return hotd0gEndings[card.dirpath]
        }
        guard let data = readpassjson(for: card),
              let suffix = EagleWalletPassDocument(data: data)?.suffix else {
            return nil
        }
        return suffix
    }

    private func backuppassjsonifneeded(card: carditem) -> Bool {
        backupService.saveIfMissing(
            source: passjsonpath(for: card),
            backup: passjsonbackuppath(for: card),
            maximumSize: 512 * 1024
        ) != .failed
    }

    private func applycardnum(card: carditem, newsuffix: String) {
        promptforrespring = false
        guard canMutateCard(card) else { return }
        guard let cardToken = EagleWalletCardOperationGate.shared.begin() else {
            status = EagleWalletCardOperationGate.busyMessage
            return
        }
        if access.providerIdentifier == "hotd0g-card" {
            editHotd0gSuffix(card: card, input: newsuffix, token: cardToken)
            return
        }
        defer { EagleWalletCardOperationGate.shared.end(cardToken) }
        guard let previous = readpassjson(for: card),
              let document = EagleWalletPassDocument(data: previous) else {
            status = EagleLocalization.text(en: "The card information could not be read.", es: "No se pudo leer la información de la tarjeta.")
            return
        }
        guard backuppassjsonifneeded(card: card) else {
            status = EagleLocalization.text(
                en: "The card information backup could not be saved or verified. No changes were made.",
                es: "No se pudo guardar o verificar la copia de la información de la tarjeta. No se realizó ningún cambio."
            )
            return
        }
        guard let edited = document.settingSuffix(newsuffix),
              edited.data.count <= 512 * 1024 else {
            status = EagleLocalization.text(en: "The card information could not be prepared.", es: "No se pudo preparar la información de la tarjeta.")
            return
        }
        switch writepassjson(card: card, previous: previous, desired: edited.data) {
        case .applied:
            clearcache(for: card)
            currentcardnum = edited.trimmed
            status = EagleLocalization.text(en: "The card ending was updated.", es: "La terminación se actualizó.")
        case .alreadyDesired:
            currentcardnum = edited.trimmed
            status = EagleLocalization.text(en: "The card ending is already set.", es: "La terminación ya está configurada.")
        case .unchanged:
            status = EagleLocalization.text(en: "The card ending was not changed. The previous information is intact.", es: "La terminación no cambió. La información anterior sigue intacta.")
        case .recovered:
            clearcache(for: card)
            currentcardnum = document.suffix ?? ""
            status = EagleLocalization.text(en: "The card change could not be verified. The previous information was restored.", es: "No se pudo verificar el cambio de la tarjeta. Se restauró la información anterior.")
        case .recoveryUnverified:
            status = EagleLocalization.text(en: "The card change and recovery could not be verified. The saved backup was kept.", es: "No se pudo verificar el cambio ni la recuperación de la tarjeta. Se conservó la copia guardada.")
        }
    }

    private func restorepassjson(card: carditem) {
        promptforrespring = false
        guard canMutateCard(card) else { return }
        guard let cardToken = EagleWalletCardOperationGate.shared.begin() else {
            status = EagleWalletCardOperationGate.busyMessage
            return
        }
        if access.providerIdentifier == "hotd0g-card" {
            restoreHotd0gSuffix(card: card, token: cardToken)
            return
        }
        defer { EagleWalletCardOperationGate.shared.end(cardToken) }
        let backup = passjsonbackuppath(for: card)
        guard backupService.backupExists(path: backup) else {
            status = EagleLocalization.text(en: "There is no saved information backup for this card.", es: "No existe una copia guardada de la información de esta tarjeta.")
            return
        }
        guard let data = backupService.readVerifiedBackup(path: backup, maximumSize: 512 * 1024),
              let originalDocument = EagleWalletPassDocument(data: data) else {
            status = EagleLocalization.text(en: "The saved information backup could not be read.", es: "No se pudo leer la copia guardada de la información.")
            return
        }
        guard let previous = readpassjson(for: card) else {
            status = EagleLocalization.text(en: "The current card information could not be read. No changes were made.", es: "No se pudo leer la información actual de la tarjeta. No se realizó ningún cambio.")
            return
        }
        switch writepassjson(card: card, previous: previous, desired: data) {
        case .applied:
            clearcache(for: card)
            currentcardnum = originalDocument.suffix ?? ""
            status = EagleLocalization.text(en: "The saved card ending was restored.", es: "Se restauró la terminación guardada de la tarjeta.")
        case .alreadyDesired:
            currentcardnum = originalDocument.suffix ?? ""
            status = EagleLocalization.text(en: "The saved card ending is already present.", es: "La terminación guardada de la tarjeta ya está presente.")
        case .unchanged:
            status = EagleLocalization.text(en: "The saved card ending was not restored. The previous information is intact.", es: "No se restauró la terminación guardada de la tarjeta. La información anterior sigue intacta.")
        case .recovered:
            clearcache(for: card)
            currentcardnum = EagleWalletPassDocument(data: previous)?.suffix ?? ""
            status = EagleLocalization.text(en: "The saved ending could not be verified. The previous information was restored.", es: "No se pudo verificar la terminación guardada. Se restauró la información anterior.")
        case .recoveryUnverified:
            status = EagleLocalization.text(en: "The saved ending and recovery could not be verified. The backup was kept.", es: "No se pudo verificar la terminación guardada ni la recuperación. Se conservó la copia.")
        }
    }

    private func applyHotd0gArtwork(
        card: carditem, data: Data, themeID: String?, token: UUID
    ) {
        let files = fileAccess
        DispatchQueue.global(qos: .userInitiated).async {
            let worker = EagleHotd0gWalletCardProvider.worker(files: files, card: card)
            let result = worker.applyArtwork(data)
            DispatchQueue.main.async {
                EagleWalletCardOperationGate.shared.end(token)
                promptforrespring = false
                switch result {
                case .unreadableCurrent:
                    status = EagleLocalization.text(en: "The current card design could not be read. No changes were made.", es: "No se pudo leer el diseño actual de la tarjeta. No se realizó ningún cambio.")
                case .backupFailed:
                    status = EagleLocalization.text(en: "The original card design could not be backed up and verified. No changes were made.", es: "No se pudo guardar y verificar el diseño original de la tarjeta. No se realizó ningún cambio.")
                case .transaction(.applied), .transaction(.alreadyDesired):
                    if let themeID { themeSelection.markApplied(themeID, to: card, artwork: data) }
                    else { themeSelection.clearActive(for: card) }
                    status = EagleLocalization.text(en: "Card bytes were written and read back. Check Wallet for the visible result.", es: "Se escribieron y verificaron los datos de la tarjeta. Comprueba el resultado visible en Wallet.")
                case .transaction(.unchanged):
                    status = EagleLocalization.text(en: "The design was not applied. The previous bytes are intact.", es: "No se aplicó el diseño. Los datos anteriores siguen intactos.")
                case .transaction(.recovered):
                    status = EagleLocalization.text(en: "The design could not be verified. The previous bytes were restored and checked.", es: "No se pudo verificar el diseño. Se restauraron y comprobaron los datos anteriores.")
                case .transaction(.recoveryUnverified):
                    status = EagleLocalization.text(en: "The card write or recovery is uncertain. The original backup is kept.", es: "La escritura o recuperación de la tarjeta es incierta. Se conserva la copia original.")
                case .missingBackup, .unreadableBackup:
                    status = EagleLocalization.text(en: "The original card backup is unavailable. No changes were made.", es: "La copia original de la tarjeta no está disponible. No se realizó ningún cambio.")
                }
                refresh()
            }
        }
    }

    private func restoreHotd0gArtwork(card: carditem, token: UUID) {
        let files = fileAccess
        DispatchQueue.global(qos: .userInitiated).async {
            let worker = EagleHotd0gWalletCardProvider.worker(files: files, card: card)
            let result = worker.restoreArtwork()
            DispatchQueue.main.async {
                EagleWalletCardOperationGate.shared.end(token)
                promptforrespring = false
                switch result {
                case .missingBackup:
                    status = EagleLocalization.text(en: "There is no saved original for this card.", es: "No hay un original guardado para esta tarjeta.")
                case .unreadableBackup:
                    status = EagleLocalization.text(en: "The saved original could not be verified. No changes were made.", es: "No se pudo verificar el original guardado. No se realizó ningún cambio.")
                case .unreadableCurrent:
                    status = EagleLocalization.text(en: "The current card could not be read. No changes were made.", es: "No se pudo leer la tarjeta actual. No se realizó ningún cambio.")
                case .transaction(.applied), .transaction(.alreadyDesired):
                    themeSelection.clearActive(for: card)
                    status = EagleLocalization.text(en: "Original card bytes were restored and read back. Check Wallet for the visible result.", es: "Se restauraron y verificaron los datos originales. Comprueba el resultado visible en Wallet.")
                case .transaction(.unchanged):
                    status = EagleLocalization.text(en: "The original could not be applied. The previous bytes are intact.", es: "No se pudo aplicar el original. Los datos anteriores siguen intactos.")
                case .transaction(.recovered):
                    status = EagleLocalization.text(en: "Restore was not verified. The previous bytes were recovered.", es: "No se verificó la restauración. Se recuperaron los datos anteriores.")
                case .transaction(.recoveryUnverified):
                    status = EagleLocalization.text(en: "Restore or recovery is uncertain. The original backup is kept.", es: "La restauración o recuperación es incierta. Se conserva la copia original.")
                case .backupFailed:
                    status = EagleLocalization.text(en: "The original backup could not be verified.", es: "No se pudo verificar la copia original.")
                }
                refresh()
            }
        }
    }

    private func editHotd0gSuffix(card: carditem, input: String, token: UUID) {
        let files = fileAccess
        DispatchQueue.global(qos: .userInitiated).async {
            let worker = EagleHotd0gWalletCardProvider.worker(files: files, card: card)
            let result = worker.editSuffix(input)
            DispatchQueue.main.async {
                EagleWalletCardOperationGate.shared.end(token)
                switch result {
                case .unreadableCurrent:
                    status = EagleLocalization.text(en: "The card information could not be read. No changes were made.", es: "No se pudo leer la información de la tarjeta. No se realizó ningún cambio.")
                case .backupFailed:
                    status = EagleLocalization.text(en: "The card information backup could not be verified. No changes were made.", es: "No se pudo verificar la copia de la tarjeta. No se realizó ningún cambio.")
                case .invalidDesired:
                    status = EagleLocalization.text(en: "The new card ending could not be prepared.", es: "No se pudo preparar la nueva terminación.")
                case .transaction(.applied, let ending), .transaction(.alreadyDesired, let ending):
                    currentcardnum = ending
                    status = EagleLocalization.text(en: "Card information bytes were written and read back. Check Wallet for the visible result.", es: "Se escribieron y verificaron los datos de la tarjeta. Comprueba el resultado visible en Wallet.")
                case .transaction(.unchanged, _):
                    status = EagleLocalization.text(en: "The card ending was not changed. Previous bytes are intact.", es: "La terminación no cambió. Los datos anteriores siguen intactos.")
                case .transaction(.recovered, _):
                    status = EagleLocalization.text(en: "The ending could not be verified. Previous bytes were restored.", es: "No se pudo verificar la terminación. Se restauraron los datos anteriores.")
                case .transaction(.recoveryUnverified, _):
                    status = EagleLocalization.text(en: "The card write or recovery is uncertain. The original backup is kept.", es: "La escritura o recuperación es incierta. Se conserva la copia original.")
                case .missingBackup, .unreadableBackup:
                    status = EagleLocalization.text(en: "The original card information is unavailable.", es: "La información original de la tarjeta no está disponible.")
                }
                refresh()
            }
        }
    }

    private func restoreHotd0gSuffix(card: carditem, token: UUID) {
        let files = fileAccess
        DispatchQueue.global(qos: .userInitiated).async {
            let worker = EagleHotd0gWalletCardProvider.worker(files: files, card: card)
            let result = worker.restoreSuffix()
            DispatchQueue.main.async {
                EagleWalletCardOperationGate.shared.end(token)
                switch result {
                case .missingBackup:
                    status = EagleLocalization.text(en: "There is no saved original card ending.", es: "No hay una terminación original guardada.")
                case .unreadableBackup:
                    status = EagleLocalization.text(en: "The saved original could not be verified. No changes were made.", es: "No se pudo verificar el original guardado. No se realizó ningún cambio.")
                case .unreadableCurrent:
                    status = EagleLocalization.text(en: "The current card information could not be read. No changes were made.", es: "No se pudo leer la información actual. No se realizó ningún cambio.")
                case .transaction(.applied, let ending), .transaction(.alreadyDesired, let ending):
                    currentcardnum = ending
                    status = EagleLocalization.text(en: "Original card information bytes were restored and read back. Check Wallet for the visible result.", es: "Se restauraron y verificaron los datos originales. Comprueba el resultado visible en Wallet.")
                case .transaction(.unchanged, _):
                    status = EagleLocalization.text(en: "The original was not applied. Previous bytes are intact.", es: "No se aplicó el original. Los datos anteriores siguen intactos.")
                case .transaction(.recovered, _):
                    status = EagleLocalization.text(en: "Restore was not verified. Previous bytes were recovered.", es: "No se verificó la restauración. Se recuperaron los datos anteriores.")
                case .transaction(.recoveryUnverified, _):
                    status = EagleLocalization.text(en: "Restore or recovery is uncertain. The original backup is kept.", es: "La restauración o recuperación es incierta. Se conserva la copia original.")
                case .backupFailed, .invalidDesired:
                    status = EagleLocalization.text(en: "The saved original card information is unavailable.", es: "La información original guardada no está disponible.")
                }
                refresh()
            }
        }
    }

    private func clearcache(for card: carditem) {
        // The file-scoped provider never owns Wallet's cache directory.
        guard access.providerIdentifier == "darksword" else { return }
        let fm = FileManager.default
        let cachepath = EagleWalletCardCachePath.path(for: card.dirpath)
        if fm.fileExists(atPath: cachepath) {
            try? fm.removeItem(atPath: cachepath)
        }
    }


}

private struct CardPhotoPicker: UIViewControllerRepresentable {
    let requestID: UUID
    @Binding var selection: CardPickedImage?
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: CardPhotoPicker

        init(_ parent: CardPhotoPicker) { self.parent = parent }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            parent.dismiss()
            guard let provider = results.first?.itemProvider else { return }
            let imageType = provider.registeredTypeIdentifiers.first {
                UTType($0)?.conforms(to: .image) == true
            } ?? UTType.image.identifier
            // The provider deletes this URL when the callback returns. Keep
            // bounded decoding inside the callback, then publish only Data.
            provider.loadFileRepresentation(forTypeIdentifier: imageType) { url, _ in
                let result = url.map(EagleWalletCardArtworkDecoder.preparePhotoFile) ?? .unreadable
                DispatchQueue.main.async {
                    self.parent.selection = CardPickedImage(
                        requestID: self.parent.requestID, result: result
                    )
                }
            }
        }
    }
}

private struct CardImageDocumentPicker: UIViewControllerRepresentable {
    let requestID: UUID
    @Binding var selection: CardPickedImage?

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types: [UTType] = [.png, .jpeg, .image]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: CardImageDocumentPicker
        init(_ parent: CardImageDocumentPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { return }
            _ = url.startAccessingSecurityScopedResource()
            defer { url.stopAccessingSecurityScopedResource() }

            parent.selection = CardPickedImage(
                requestID: parent.requestID,
                result: EagleWalletCardImportReader.read(url)
            )
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {}
    }
}
