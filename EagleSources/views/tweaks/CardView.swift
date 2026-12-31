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
    private var fileAccess: EagleWalletCardFileAccess {
        activeMutationContext?.files ?? cardsContext?.files ?? access.files
    }
    private func backupPath(for target: String) -> String {
        (activeMutationContext ?? cardsContext)?.backupPath(for: target) ?? access.backupPath(for: target)
    }
    private var backupService: EagleWalletCardBackupService { .init(files: fileAccess) }
    private var themeSelection: EagleWalletThemeSelection { .init() }
    @State private var cards: [carditem] = []
    @State private var cardScanStatus: EagleWalletCardScanResult.Status = .unknownLayout
    @State private var status: String?
    @State private var working = false
    @State private var cardScanID = UUID()
    @State private var cardsProviderIdentity: EagleWalletCardProviderIdentity?
    @State private var cardsContext: EagleWalletCardOperationContext?
    @State private var activeMutationContext: EagleWalletCardOperationContext?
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
    @State private var themeAwaitingCard: EagleWalletTheme?
    @State private var showCardChooser = false
    @State private var activeThemeIDs: Set<String> = []
    /// What the menu was asked to do, while the person says to which card.
    @State private var errandAwaitingCard: CardErrand?
    @State private var showErrandChooser = false
    @State private var showsCardSkin = false
    /// Downloaded by the person from CardSkin, until its site has closed.
    @State private var cardSkinPicture: Data?
    /// The same one, while Wallet is still being read.
    @State private var pictureAwaitingCard: Data?
    /// What each card is called in the list, read with the cards: SwiftUI may build that list at any time.
    @State private var cardLabels: [String: String] = [:]
    @State private var hotd0gArtwork: [String: Data] = [:]
    @State private var hotd0gEndings: [String: String] = [:]
    @State private var hotd0gNames: [String: String] = [:]
    @State private var hotd0gDocumentBackups: Set<String> = []
    @State private var promptforrespring = false
    @State private var artworkProbeRequestID = UUID()
    @State private var artworkProbeCardID: String?
    @State private var artworkProbePath: String?
    @State private var artworkProbeChecking = false
    @State private var artworkWritableCardID: String?
    @State private var pendingArtworkAction: PendingArtworkAction?

    private typealias carditem = EagleWalletCard

    /// What the menu does to one of the person's own cards.
    private enum CardErrand {
        case replace(replaceoption)
        case put(Data)
        case editEnding
        case restore

        /// Nothing else is asked before it: the card is, even when there is only one.
        var changesAtOnce: Bool {
            if case .put = self { return true }
            return false
        }
    }

    private enum PendingArtworkAction {
        case chooseImage(carditem, replaceoption)
        case applyTheme(EagleWalletTheme, carditem)
        case applyImage(carditem, Data)
    }

    var body: some View {
        CardThemeGalleryView(
            activeThemeIDs: activeThemeIDs,
            isCheckingCard: artworkProbeChecking || working && (themeAwaitingCard != nil || pictureAwaitingCard != nil),
            onApply: { theme in
                pictureAwaitingCard = nil
                themeAwaitingCard = theme
                presentPendingThemeIfReady()
            },
            onCardSkin: { showsCardSkin = true }
        )
        .overlay(alignment: .bottom) { cardChooser }
        .eagleScreenBackdrop()
        .navigationTitle(EagleLocalization.text(en: "Card", es: "Tarjeta"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { ownCardMenu }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    refresh()
                    Task { await EagleCardThemeStore.shared.refresh(force: true) }
                } label: {
                    if working {
                        EagleMarkSpinner(size: 18)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(working)
                .accessibilityLabel(EagleLocalization.text(en: "Refresh collection", es: "Actualizar colección"))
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
        .fullScreenCover(isPresented: $showsCardSkin, onDismiss: {
            // Once it is out of the way, there is room to ask which card.
            pictureAwaitingCard = cardSkinPicture
            cardSkinPicture = nil
            putPictureIfReady()
        }) {
            EagleCardSkinView { cardSkinPicture = $0 }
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
        .task {
            let availability = EaglePrepareAvailability()
            await availability.refreshIfNeeded()
            guard !Task.isCancelled else { return }
            access.refreshProviderSelection()
            // Not again when this same provider has already read them.
            if access.canDiscover, !access.admitsDiscovery(cardsProviderIdentity) { refresh() }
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
                errandAwaitingCard = nil
                showErrandChooser = false
                shownumbereditor = false
                putPictureIfReady()
            }
        }
    }

    // MARK: - The person's own cards, only ever named

    /// Where the list of cards comes out of: over the main button, so that the theme is still seen meanwhile.
    private var cardChooser: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .padding(.bottom, 74)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .confirmationDialog(
                EagleLocalization.text(en: "Choose a card", es: "Elige una tarjeta"),
                isPresented: $showCardChooser,
                titleVisibility: .visible
            ) {
                cardNames { card in
                    if let theme = themeAwaitingCard {
                        beginArtworkProbe(for: card, action: .applyTheme(theme, card))
                    }
                    themeAwaitingCard = nil
                }
                Button(EagleLocalization.text(en: "Cancel", es: "Cancelar"), role: .cancel) {
                    themeAwaitingCard = nil
                }
            } message: {
                Text(EagleLocalization.text(en: "Which card should use this theme?", es: "¿Qué tarjeta usará este tema?"))
            }
            .confirmationDialog(
                EagleLocalization.text(en: "Choose a card", es: "Elige una tarjeta"),
                isPresented: $showErrandChooser,
                titleVisibility: .visible
            ) {
                cardNames { card in
                    if let errand = errandAwaitingCard { run(errand, on: card) }
                    errandAwaitingCard = nil
                }
                Button(EagleLocalization.text(en: "Cancel", es: "Cancelar"), role: .cancel) {
                    errandAwaitingCard = nil
                }
            }
    }

    private func cardNames(choose: @escaping (carditem) -> Void) -> some View {
        ForEach(Array(cards.enumerated()), id: \.element.id) { entry in
            let card = entry.element
            let description = cardLabels[card.dirpath] ?? readcardnum(for: card).flatMap { $0.isEmpty ? nil : "•••• \($0)" }
                ?? cardName(for: card)
                ?? EagleLocalization.text(en: "Wallet card", es: "Tarjeta de Wallet")
            Button("\(entry.offset + 1). \(description)") { choose(card) }
        }
    }

    /// Whatever else can be done to a card of the person's own, without showing it.
    private var ownCardMenu: some View {
        Menu {
            Group {
                Button { begin(.replace(.photos)) } label: {
                    Label(EagleLocalization.text(en: "Choose from Photos", es: "Elegir de Fotos"), systemImage: "photo.on.rectangle")
                }
                Button { begin(.replace(.files)) } label: {
                    Label(EagleLocalization.text(en: "Choose from Files", es: "Elegir de Archivos"), systemImage: "folder")
                }
                Button { begin(.editEnding) } label: {
                    Label(EagleLocalization.text(en: "Edit card ending", es: "Editar terminación"), systemImage: "number")
                }
                Button(role: .destructive) { begin(.restore) } label: {
                    Label(
                        EagleLocalization.text(en: "Restore saved card design", es: "Restaurar diseño guardado de la tarjeta"),
                        systemImage: "arrow.uturn.backward"
                    )
                }
            }
            .disabled(!access.canMutate || working || artworkProbeChecking)
            Divider()
            Link(
                EagleLocalization.text(en: "Original idea by drkm9743", es: "Idea original de drkm9743"),
                destination: URL(string: "https://github.com/drkm9743")!
            )
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel(EagleLocalization.text(en: "More options", es: "Más opciones"))
    }

    /// With one card there is nothing to choose.
    private func begin(_ errand: CardErrand) {
        guard access.canMutate, !working else { return }
        if cards.isEmpty {
            status = noCardMessage
        } else if cards.count == 1, !errand.changesAtOnce {
            run(errand, on: cards[0])
        } else {
            errandAwaitingCard = errand
            showErrandChooser = true
        }
    }

    private func run(_ errand: CardErrand, on card: carditem) {
        guard access.canMutate else { return }
        switch errand {
        case .replace(let option):
            beginArtworkProbe(for: card, action: .chooseImage(card, option))
        case .put(let data):
            beginArtworkProbe(for: card, action: .applyImage(card, data))
        case .editEnding:
            pendingnumcard = card
            currentcardnum = readcardnum(for: card) ?? ""
            cardnuminput = currentcardnum
            shownumbereditor = true
        case .restore:
            pendingrestorecard = card
            restoreimg(card: card)
        }
    }

    private func invalidateCardContext() {
        // A scan or picker from an old provider session must not revive an
        // artwork path even when both readiness flags remain true.
        cancelArtworkProbe()
        cardScanID = UUID()
        cardsProviderIdentity = nil
        cardsContext?.finish()
        cardsContext = nil
        cards = []
        cardScanStatus = .unknownLayout
        activeThemeIDs = []
        cardLabels = [:]
        hotd0gArtwork = [:]
        hotd0gEndings = [:]
        hotd0gNames = [:]
        hotd0gDocumentBackups = []
        working = false
        imageRequestID = nil
        imageProviderIdentity = nil
        pendingcard = nil
        pendingnumcard = nil
        pendingrestorecard = nil
        themeAwaitingCard = nil
        showCardChooser = false
        errandAwaitingCard = nil
        showErrandChooser = false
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

    private func mutationContext(for card: carditem) -> EagleWalletCardOperationContext? {
        guard let context = access.captureContext(
            expected: cardsProviderIdentity,
            mutationTargets: [card.imgpath, passjsonpath(for: card)]
        ) else {
            promptforrespring = false
            status = EagleLocalization.text(
                en: "Card access changed. Search for cards again before applying.",
                es: "Cambió el acceso a la tarjeta. Busca tarjetas de nuevo antes de aplicar."
            )
            return nil
        }
        return context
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
        guard let context = access.captureContext() else { return }
        let providerIdentity = context.providerIdentity
        let scanCards = context.scanCards
        let useHotd0g = context.providerIdentifier == "hotd0g-card"
        let files = context.files
        cardScanID = requestID
        working = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = scanCards()
            var artwork: [String: Data] = [:]
            var endings: [String: String] = [:]
            var names: [String: String] = [:]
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
                        let pass = EagleWalletPassDocument(data: data)
                        endings[card.dirpath] = pass?.suffix
                        names[card.dirpath] = pass?.name
                    }
                    if EagleHotd0gWalletCardProvider.hasPossibleBackup(
                        for: document, files: files
                    ) {
                        documentBackups.insert(card.dirpath)
                    }
                }
            }
            // Read here for `updateActiveThemes`: on the main thread they would hold the screen.
            var current: [String: Data] = [:]
            var labels: [String: String] = [:]
            if !useHotd0g {
                for card in result.cards {
                    let pass = files.readCompletePreferLocal(path: card.dirpath + "/pass.json", maximumSize: 512 * 1024)
                        .flatMap { EagleWalletPassDocument(data: $0) }
                    if let suffix = pass?.suffix, !suffix.isEmpty { labels[card.dirpath] = "•••• \(suffix)" }
                    else if let name = pass?.name { labels[card.dirpath] = name }
                }
                var bytes = 0
                for card in result.cards where bytes < 32 * 1024 * 1024 {
                    guard let data = files.readCompletePreferLocal(path: card.imgpath, maximumSize: 16 * 1024 * 1024) else { continue }
                    current[card.imgpath] = data
                    bytes += data.count
                }
            }
            DispatchQueue.main.async {
                guard self.access.admitsDiscovery(providerIdentity),
                      EagleWalletCardScanAdmission.accepts(
                    receivedRequestID: requestID, activeRequestID: self.cardScanID,
                    sandboxReady: self.access.canDiscover
                ) else {
                    context.finish()
                    if self.cardScanID == requestID { self.working = false }
                    return
                }
                self.cards = result.cards
                self.cardLabels = labels
                self.hotd0gArtwork = artwork
                self.hotd0gEndings = endings
                self.hotd0gNames = names
                self.hotd0gDocumentBackups = documentBackups
                self.cardsContext?.finish()
                self.cardsContext = context
                self.cardsProviderIdentity = providerIdentity
                self.cardScanStatus = result.status
                self.working = false
                self.updateActiveThemes(reading: current)
                if self.themeAwaitingCard != nil, !self.showCardChooser {
                    self.presentPendingThemeIfReady()
                } else {
                    self.putPictureIfReady()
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
            status = noCardMessage
        case 1:
            themeAwaitingCard = nil
            beginArtworkProbe(for: cards[0], action: .applyTheme(theme, cards[0]))
        default:
            themeAwaitingCard = theme
            // The chooser opens from presentPendingThemeIfReady.
        }
    }

    private func presentPendingThemeIfReady() {
        guard let theme = themeAwaitingCard, !working else { return }
        // With one card it is asked too: tapping a theme never changes Wallet by itself.
        if access.canMutate && !cards.isEmpty {
            showCardChooser = true
        } else {
            applyThemeToChosenCard(theme)
        }
    }

    /// The downloaded card. If Wallet is being read, it waits for it instead of getting lost.
    private func putPictureIfReady() {
        guard let picture = pictureAwaitingCard else { return }
        guard access.canMutate else {
            pictureAwaitingCard = nil
            status = EagleLocalization.text(
                en: "Card access changed. Search for cards again before applying.",
                es: "Cambió el acceso a la tarjeta. Busca tarjetas de nuevo antes de aplicar."
            )
            return
        }
        guard !working else { return }
        pictureAwaitingCard = nil
        begin(.put(picture))
    }

    private func updateActiveThemes(reading current: [String: Data] = [:]) {
        guard access.admitsDiscovery(cardsProviderIdentity) else {
            activeThemeIDs = []
            return
        }
        activeThemeIDs = Set(cards.compactMap { card in
            themeSelection.activeThemeID(
                for: card,
                currentArtwork: access.providerIdentifier == "hotd0g-card"
                    ? hotd0gArtwork[card.imgpath]
                    : current[card.imgpath]
                        ?? fileAccess.readCompletePreferLocal(path: card.imgpath, maximumSize: 16 * 1024 * 1024)
            )
        })
    }

    /// Why there is no card to choose.
    private var noCardMessage: String { "\(emptyCardTitle)\n\n\(emptyCardDetail)" }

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

    private func applyreplace(card: carditem, imgdata: Data, themeID: String? = nil) {
        guard canApplyArtworkCard(card) else { return }
        guard let context = mutationContext(for: card) else { return }
        guard let cardToken = EagleWalletCardOperationGate.shared.begin() else {
            promptforrespring = false
            status = EagleWalletCardOperationGate.busyMessage
            return
        }
        var handedToWorker = false
        defer {
            if !handedToWorker { context.finish(); EagleWalletCardOperationGate.shared.end(cardToken) }
        }
        let previousContext = activeMutationContext
        activeMutationContext = context
        defer { activeMutationContext = previousContext }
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
        if context.providerIdentifier == "hotd0g-card" {
            handedToWorker = true
            applyHotd0gArtwork(card: card, data: data, themeID: themeID, context: context, token: cardToken)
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
            backup: backupPath(for: card.imgpath),
            maximumSize: 16 * 1024 * 1024
        ) != .failed
    }

    private func restoreimg(card: carditem) {
        guard canMutateCard(card) else { return }
        guard let context = mutationContext(for: card) else { return }
        guard let cardToken = EagleWalletCardOperationGate.shared.begin() else {
            promptforrespring = false
            status = EagleWalletCardOperationGate.busyMessage
            return
        }
        let previousContext = activeMutationContext
        activeMutationContext = context
        defer { activeMutationContext = previousContext }
        if context.providerIdentifier == "hotd0g-card" {
            restoreHotd0gArtwork(card: card, context: context, token: cardToken)
            return
        }
        defer { context.finish(); EagleWalletCardOperationGate.shared.end(cardToken) }
        let backuppath = backupPath(for: card.imgpath)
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
        backupPath(for: passjsonpath(for: card))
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

    /// Its name in Wallet, to tell apart the cards without an ending.
    private func cardName(for card: carditem) -> String? {
        if access.providerIdentifier == "hotd0g-card" { return hotd0gNames[card.dirpath] }
        return readpassjson(for: card).flatMap { EagleWalletPassDocument(data: $0)?.name }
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
        guard let context = mutationContext(for: card) else { return }
        guard let cardToken = EagleWalletCardOperationGate.shared.begin() else {
            status = EagleWalletCardOperationGate.busyMessage
            return
        }
        let previousContext = activeMutationContext
        activeMutationContext = context
        defer { activeMutationContext = previousContext }
        if context.providerIdentifier == "hotd0g-card" {
            editHotd0gSuffix(card: card, input: newsuffix, context: context, token: cardToken)
            return
        }
        defer { context.finish(); EagleWalletCardOperationGate.shared.end(cardToken) }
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
        guard let context = mutationContext(for: card) else { return }
        guard let cardToken = EagleWalletCardOperationGate.shared.begin() else {
            status = EagleWalletCardOperationGate.busyMessage
            return
        }
        let previousContext = activeMutationContext
        activeMutationContext = context
        defer { activeMutationContext = previousContext }
        if context.providerIdentifier == "hotd0g-card" {
            restoreHotd0gSuffix(card: card, context: context, token: cardToken)
            return
        }
        defer { context.finish(); EagleWalletCardOperationGate.shared.end(cardToken) }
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
        card: carditem, data: Data, themeID: String?, context: EagleWalletCardOperationContext, token: UUID
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let worker = EagleHotd0gWalletCardProvider.worker(context: context, card: card)
            let result = worker.applyArtwork(data)
            DispatchQueue.main.async {
                context.finish()
                EagleWalletCardOperationGate.shared.end(token)
                guard access.admitsMutation(context.providerIdentity),
                      cardsProviderIdentity == context.providerIdentity else {
                    promptforrespring = false
                    status = EagleLocalization.text(
                        en: "Card access changed. Search for cards again before applying.",
                        es: "Cambió el acceso a la tarjeta. Busca tarjetas de nuevo antes de aplicar."
                    )
                    refresh()
                    return
                }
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

    private func restoreHotd0gArtwork(card: carditem, context: EagleWalletCardOperationContext, token: UUID) {
        DispatchQueue.global(qos: .userInitiated).async {
            let worker = EagleHotd0gWalletCardProvider.worker(context: context, card: card)
            let result = worker.restoreArtwork()
            DispatchQueue.main.async {
                context.finish()
                EagleWalletCardOperationGate.shared.end(token)
                guard access.admitsMutation(context.providerIdentity),
                      cardsProviderIdentity == context.providerIdentity else {
                    promptforrespring = false
                    status = EagleLocalization.text(
                        en: "Card access changed. Search for cards again before applying.",
                        es: "Cambió el acceso a la tarjeta. Busca tarjetas de nuevo antes de aplicar."
                    )
                    refresh()
                    return
                }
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

    private func editHotd0gSuffix(card: carditem, input: String, context: EagleWalletCardOperationContext, token: UUID) {
        DispatchQueue.global(qos: .userInitiated).async {
            let worker = EagleHotd0gWalletCardProvider.worker(context: context, card: card)
            let result = worker.editSuffix(input)
            DispatchQueue.main.async {
                context.finish()
                EagleWalletCardOperationGate.shared.end(token)
                guard access.admitsMutation(context.providerIdentity),
                      cardsProviderIdentity == context.providerIdentity else {
                    promptforrespring = false
                    status = EagleLocalization.text(
                        en: "Card access changed. Search for cards again before applying.",
                        es: "Cambió el acceso a la tarjeta. Busca tarjetas de nuevo antes de aplicar."
                    )
                    refresh()
                    return
                }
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

    private func restoreHotd0gSuffix(card: carditem, context: EagleWalletCardOperationContext, token: UUID) {
        DispatchQueue.global(qos: .userInitiated).async {
            let worker = EagleHotd0gWalletCardProvider.worker(context: context, card: card)
            let result = worker.restoreSuffix()
            DispatchQueue.main.async {
                context.finish()
                EagleWalletCardOperationGate.shared.end(token)
                guard access.admitsMutation(context.providerIdentity),
                      cardsProviderIdentity == context.providerIdentity else {
                    promptforrespring = false
                    status = EagleLocalization.text(
                        en: "Card access changed. Search for cards again before applying.",
                        es: "Cambió el acceso a la tarjeta. Busca tarjetas de nuevo antes de aplicar."
                    )
                    refresh()
                    return
                }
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
        // Its ending may be another one now: the list reads it again.
        cardLabels[card.dirpath] = nil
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
