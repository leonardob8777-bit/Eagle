import Combine
import SwiftUI
import WebKit

/// What Eagle knows of CardSkin: its address and how to show its pages on an iPhone. No picture of theirs is
/// listed or hosted by Eagle: only what each person downloads stays, on their own iPhone.
nonisolated enum EagleCardSkinSite {
    static let host = "cardskin.app"
    static let maximumBytes: Int64 = 32 * 1024 * 1024

    /// All of its cards, or those that are searched for.
    static func gallery(search: String = "") -> URL {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        parts.path = "/gallery"
        if !search.isEmpty {
            parts.queryItems = [URLQueryItem(name: "q", value: search)]
            // On its own, a plus sign is a space for the site.
            let query = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            parts.percentEncodedQuery = query
        }
        return parts.url!
    }

    /// What one of those pages was searched for.
    static func search(in gallery: URL) -> String {
        let address = gallery.absoluteString.replacingOccurrences(of: "+", with: "%20")
        return URLComponents(string: address)?.queryItems?.first { $0.name == "q" }?.value ?? ""
    }

    static func owns(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == Self.host || host.hasSuffix("." + Self.host)
    }

    /// What its own Download button gives: a file of the site, or one its editor has just drawn on the page.
    static func givesDownload(_ url: URL?, from page: URL?) -> Bool {
        guard let url, owns(page) else { return false }
        switch url.scheme {
        case "blob": return url.absoluteString.hasPrefix("blob:https://\(host)/")
        case "data": return url.absoluteString.hasPrefix("data:image/")
        default: return owns(url)
        }
    }
}

/// The site's pages as they fit in Eagle: the cards at once, on the same black or white as the app, without its
/// menus, filters and long lists around them. Who made each card, whose design it is, what it may be used for and
/// the way to report it stay on the card, and the foot of the page stays too. If the site changes, what this no
/// longer finds is simply shown as it comes.
nonisolated enum EagleCardSkinStyle {
    static func script(language: String) -> String {
        """
        (() => {
          if (location.hostname !== '\(EagleCardSkinSite.host)') return;
          try { localStorage.setItem('cardskin-lang', '\(language)'); } catch (_) {}
          const root = document.documentElement;
          const style = document.createElement('style');
          style.textContent = `\(css)`;
          // Always the last one: between two styles that say the same thing, the last is the one that counts.
          const place = () => { if (root.lastElementChild !== style) root.appendChild(style); };
          place();
          new MutationObserver(place).observe(root, { childList: true });
        })();
        """
    }

    private static let css = """
    :root[data-theme=dark] { --bg: #000; --text: #fff; --muted: #8e8e93; --line: #ffffff24; --surface: #1c1c1e; --surface-2: #1c1c1e; --sheet: #161618; }
    :root[data-theme=light] { --bg: #fff; --text: #000; --muted: #6c6c70; --line: #0000001f; --surface: #f2f2f7; --surface-2: #f2f2f7; --sheet: #fff; }
    body { font-family: -apple-system, system-ui, sans-serif; }
    /* A long press does nothing: "Save to Photos" needs a permission that Eagle does not ask for. */
    body { -webkit-touch-callout: none; -webkit-user-select: none; }
    input, textarea { -webkit-user-select: text; }
    .nav, .page-head, .gallery-tools, .gallery-filters, .gallery-tags, .filter-line, .browse-links, .browse-back,
    .empty-state button, .card-grid .card-thumb-meta, .pop-prev, .pop-next, .stage-row, .creator-line .avatar,
    .card-detail-info .tag-row, .like-button, .edit-button, .card-about, .card-facts, .card-meta, .auth-providers,
    .source-box .kind-badge, a[href^="/make"], a[href^="/upload"] { display: none !important; }
    .page { min-height: 100vh; }
    .site-wrap { padding: 16px 16px 40px; }
    .card-grid { gap: 18px 14px; }
    .card-grid .card-image { position: relative; }
    .card-grid .card-image::after { content: ""; position: absolute; inset: 0; border-radius: inherit; box-shadow: inset 0 0 0 1px var(--line); }
    .card-thumb-title { margin-top: 8px; font-size: 13px; font-weight: 500; }
    .button-primary { border-radius: 15px; min-height: 52px; font-size: 17px; }
    .card-pop .pop-panel { top: auto; max-height: calc(100% - 10px); }
    .card-pop .pop-surface { background: var(--sheet); box-shadow: none; }
    .card-pop .pop-backdrop { -webkit-mask-image: linear-gradient(transparent 20vh, #000 calc(20vh + 72px)); }
    [data-theme=light] .card-pop .pop-backdrop { background: #0003; }
    .card-pop .pop-close:focus-visible { outline: none; }
    .card-pop .card-detail-info { gap: 6px; padding-top: 18px; }
    .card-pop .card-actions { background: var(--sheet); border: 0; padding-top: 14px; }
    .creator-line, .source-box { color: var(--muted); }
    .source-box { border: 0; padding: 0; margin-top: 10px; font-size: 13px; }
    @media (prefers-reduced-motion: no-preference) {
      .card-grid .card-thumb { animation: eagle-in .5s cubic-bezier(.16, 1, .3, 1) both; }
      .card-grid .card-thumb:nth-child(even) { animation-delay: .06s; }
      @keyframes eagle-in { from { opacity: 0; transform: translateY(16px) scale(.96); } }
    }
    """
}

/// A card the person has downloaded from the site, already read.
struct EagleCardSkinPicture: Identifiable {
    let id = UUID()
    let data: Data
    let image: UIImage
    /// Which one it is of those kept on the iPhone, when it has been opened from there.
    var kept: EagleCardSkinLibrary.Card?
}

/// The site itself, in a web view of the system. Eagle neither asks it for files by its own nor passes for
/// another browser: a picture only arrives when the person taps Download on the page.
final class EagleCardSkinBrowser: NSObject, ObservableObject {
    @Published private(set) var isLoading = false
    @Published private(set) var failed = false
    @Published private(set) var isReceiving = false
    /// On one of the site's other pages, such as its terms, which have no way back of their own here.
    @Published private(set) var isAway = false
    /// Going back in the page brings back an earlier search: this one.
    let wentBack = PassthroughSubject<String, Never>()
    @Published var picture: EagleCardSkinPicture?
    @Published var message: String?

    let web: WKWebView
    private var wanted: URL?
    private var asked: WKNavigation?
    private var insisted: URL?
    private var isOvertaken = false
    private var isGoingBack = false
    private var download: WKDownload?
    private var file: URL?
    private var watching: Set<AnyCancellable> = []
    private var progress: AnyCancellable?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(WKUserScript(
            source: EagleCardSkinStyle.script(language: EagleLocalization.language.rawValue),
            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient
        ))
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.isOpaque = false
        web.backgroundColor = .clear
        // Dragging the cards puts the keyboard away.
        web.scrollView.keyboardDismissMode = .onDrag
        // The page may open and its cards not come: pulling it down asks for them again.
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak web] _ in web?.reload() }, for: .valueChanged)
        web.scrollView.refreshControl = refresh
        web.publisher(for: \.isLoading).sink { [weak self, weak refresh] loading in
            self?.isLoading = loading
            if !loading { refresh?.endRefreshing() }
        }.store(in: &watching)
        web.publisher(for: \.url).sink { [weak self] url in
            let path = url?.path ?? ""
            self?.isAway = !path.isEmpty && !path.hasPrefix("/gallery") && !path.hasPrefix("/card")
        }.store(in: &watching)
    }

    func open(_ url: URL) {
        wanted = url
        failed = false
        asked = web.load(URLRequest(url: url))
    }

    /// Whether those cards are the ones on screen, or already on their way.
    func shows(search: String) -> Bool {
        guard !failed, let url = web.url, url.path == "/gallery" else { return false }
        return EagleCardSkinSite.search(in: url) == search
    }

    func retry() {
        if let wanted { open(wanted) }
    }

    /// Leaves nothing behind: neither a download halfway nor its file.
    func stop() {
        web.stopLoading()
        endDownload()
    }

    private func endDownload() {
        progress = nil
        download?.cancel()
        download = nil
        isReceiving = false
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
    }

    private func refuse(_ text: String) {
        endDownload()
        message = text
    }

    private static var unreadable: String {
        EagleLocalization.text(
            en: "The selected image could not be read. No card was changed.",
            es: "No se pudo leer la imagen seleccionada. No se cambió la tarjeta."
        )
    }

    private static var tooLarge: String {
        EagleLocalization.text(
            en: "The selected image exceeds Card's size limits. No card was changed.",
            es: "La imagen seleccionada supera los límites de tamaño de Card. No se cambió la tarjeta."
        )
    }

    private static var notDownloaded: String {
        EagleLocalization.text(
            en: "CardSkin did not send the card. Try again in a moment.",
            es: "CardSkin no envió la tarjeta. Inténtalo de nuevo en un momento."
        )
    }
}

extension EagleCardSkinBrowser: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        let url = action.request.url
        if action.shouldPerformDownload {
            return EagleCardSkinSite.givesDownload(url, from: webView.url) ? .download : .cancel
        }
        // Something inside the page, such as its check against robots, is the page's own business.
        if let frame = action.targetFrame, !frame.isMainFrame { return .allow }
        if EagleCardSkinSite.owns(url) || url?.absoluteString == "about:blank" {
            isGoingBack = action.navigationType == .backForward
            return .allow
        }
        openOutside(url, tapped: action.navigationType == .linkActivated)
        return .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard response.isForMainFrame else { return .allow }
        let http = response.response as? HTTPURLResponse
        // The site is down: Eagle's own notice, with its button. Any other answer is for the page to explain.
        if let http, http.statusCode >= 500 {
            failed = true
            return .cancel
        }
        let isFile = http?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true
            || response.response.mimeType?.hasPrefix("image/") == true
        if isFile, http?.statusCode == 200, EagleCardSkinSite.owns(response.response.url) { return .download }
        return response.canShowMIMEType ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        receive(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        receive(download)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation?) { failed = false }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation?) {
        let wasOvertaken = isOvertaken
        isOvertaken = false
        guard let url = webView.url, url.path == "/gallery" else { return }
        if isGoingBack {
            wanted = url
            wentBack.send(EagleCardSkinSite.search(in: url))
        } else if wasOvertaken, let wanted, wanted != url, insisted != wanted {
            // The page went on by itself just as a search began, as it does when it opens: once more.
            insisted = wanted
            open(wanted)
        } else {
            insisted = nil
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error) {
        // Turned into a download, or left for another page: not a failure.
        let error = error as NSError
        if navigation != nil, navigation === asked, error.code == NSURLErrorCancelled { isOvertaken = true }
        guard error.code != NSURLErrorCancelled, error.domain != "WebKitErrorDomain" else { return }
        failed = true
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    /// A link meant for a new window opens in this one.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if EagleCardSkinSite.owns(action.request.url) {
            webView.load(action.request)
        } else {
            openOutside(action.request.url, tapped: true)
        }
        return nil
    }

    private func openOutside(_ url: URL?, tapped: Bool) {
        guard tapped, let url, ["https", "http", "mailto"].contains(url.scheme) else { return }
        UIApplication.shared.open(url)
    }
}

extension EagleCardSkinBrowser: WKDownloadDelegate {
    private func receive(_ download: WKDownload) {
        endDownload()
        self.download = download
        download.delegate = self
        isReceiving = true
        progress = download.progress.publisher(for: \.completedUnitCount)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] count in
                if count > EagleCardSkinSite.maximumBytes { self?.refuse(Self.tooLarge) }
            }
    }

    func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String
    ) async -> URL? {
        guard download === self.download else { return nil }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            refuse(Self.notDownloaded)
            return nil
        }
        guard response.mimeType?.hasPrefix("image/") == true else {
            refuse(Self.unreadable)
            return nil
        }
        guard response.expectedContentLength <= EagleCardSkinSite.maximumBytes else {
            refuse(Self.tooLarge)
            return nil
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("EagleCardSkin-\(UUID().uuidString)")
        self.file = file
        return file
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard download === self.download, let file else { return }
        self.download = nil
        Task {
            // The same reader as a photo of the person's own.
            let result = await Task.detached(priority: .userInitiated) {
                let result = EagleWalletCardArtworkDecoder.preparePhotoFile(file)
                // Kept from now on: whatever happens next, it does not have to be downloaded again.
                if case .loaded(let data) = result { EagleCardSkinLibrary.keep(data) }
                return result
            }.value
            EagleCardSkinLibrary.shared.refresh()
            guard self.file == file else { return }
            endDownload()
            switch result {
            case .loaded(let data):
                if let image = UIImage(data: data) {
                    picture = EagleCardSkinPicture(data: data, image: image)
                    // The page goes back to its cards, below what has arrived.
                    web.evaluateJavaScript(
                        "document.querySelector('.card-pop .pop-close')?.click()", in: nil, in: .defaultClient
                    )
                } else {
                    message = Self.unreadable
                }
            case .tooLarge: message = Self.tooLarge
            case .unreadable: message = Self.unreadable
            }
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard download === self.download else { return }
        refuse(Self.notDownloaded)
    }
}

/// CardSkin inside Eagle: all of its cards with one line to search for one, and those already downloaded.
struct EagleCardSkinView: View {
    /// The card that was downloaded, to put on one of the person's own. CardView asks which one, and writes it.
    let onApply: (Data) -> Void
    @StateObject private var browser = EagleCardSkinBrowser()
    @ObservedObject private var library = EagleCardSkinLibrary.shared
    @State private var showsDownloads = false
    @State private var search = ""
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss

    private var page: URL {
        EagleCardSkinSite.gallery(search: search.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        option(EagleLocalization.text(en: "All", es: "Todas"), downloads: false)
                        option(EagleLocalization.text(en: "Downloaded", es: "Descargadas"), downloads: true)
                    }
                    if !showsDownloads { field }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                ZStack {
                    // Always there, to be found as it was left.
                    EagleCardSkinPage(web: browser.web, isHidden: browser.failed || showsDownloads)
                        .ignoresSafeArea(edges: .bottom)
                    if showsDownloads {
                        EagleCardSkinDownloads(library: library, open: open)
                    } else if browser.failed {
                        EagleGalleryNotice(
                            message: EagleLocalization.text(en: "CardSkin could not be opened.", es: "No se pudo abrir CardSkin."),
                            actionTitle: EagleLocalization.text(en: "Try again", es: "Reintentar")
                        ) { browser.retry() }
                    }
                }
                // The cards fade as they go up, instead of being cut by a line.
                .overlay(alignment: .top) {
                    LinearGradient(
                        colors: [Color(uiColor: .systemBackground), Color(uiColor: .systemBackground).opacity(0)],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: 16)
                    .allowsHitTesting(false)
                }
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("CardSkin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(EagleLocalization.text(en: "Close", es: "Cerrar")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if browser.isAway, !showsDownloads {
                        Button { browser.open(page) } label: { Image(systemName: "chevron.backward") }
                            .accessibilityLabel(EagleLocalization.text(en: "Back", es: "Atrás"))
                    }
                }
            }
        }
        .task(id: page) {
            // While it is being written, not at every letter.
            if !search.isEmpty { try? await Task.sleep(nanoseconds: 600_000_000) }
            // Already there, such as after a letter typed and deleted: it keeps its place.
            guard !Task.isCancelled, !browser.shows(search: EagleCardSkinSite.search(in: page)) else { return }
            browser.open(page)
        }
        .onReceive(browser.wentBack) { earlier in
            // The field says what is seen.
            if !typing { search = earlier }
        }
        .sheet(item: $browser.picture) { picture in
            EagleCardSkinPictureView(image: picture.image, apply: {
                onApply(picture.data)
                dismiss()
            }, remove: picture.kept.map { card in
                {
                    browser.picture = nil
                    library.remove(card)
                }
            })
        }
        .alert("CardSkin", isPresented: Binding(
            get: { browser.message != nil }, set: { if !$0 { browser.message = nil } }
        )) {
            Button(EagleLocalization.text(en: "OK", es: "Aceptar")) { browser.message = nil }
        } message: {
            Text(browser.message ?? "")
        }
        .onDisappear { browser.stop() }
    }

    /// One of those kept, as if it had just arrived.
    private func open(_ card: EagleCardSkinLibrary.Card) {
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: card.file) }.value
            guard let data, let image = UIImage(data: data) else { return library.refresh() }
            browser.picture = EagleCardSkinPicture(data: data, image: image, kept: card)
        }
    }

    /// Like the options of the Card screen.
    private func option(_ title: String, downloads: Bool) -> some View {
        let chosen = showsDownloads == downloads
        return Button {
            guard !chosen else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            typing = false
            showsDownloads = downloads
        } label: {
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
                .eagleGalleryTab(selected: chosen)
        }
        .buttonStyle(EaglePressableStyle())
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var field: some View {
        HStack(spacing: 8) {
            // While something is on its way, in the same place.
            ZStack {
                if browser.isLoading || browser.isReceiving {
                    EagleMarkSpinner(size: 16)
                } else {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                }
            }
            .frame(width: 20)
            .accessibilityHidden(true)
            TextField(EagleLocalization.text(en: "Search cards", es: "Buscar tarjetas"), text: $search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($typing)
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .padding(.trailing, -14)
                .accessibilityLabel(EagleLocalization.text(en: "Clear search", es: "Borrar búsqueda"))
            }
        }
        .padding(.horizontal, 14)
        .eagleGalleryTab(selected: false)
        .onTapGesture { typing = true }
    }
}

private struct EagleCardSkinPage: UIViewRepresentable {
    let web: WKWebView
    /// By the view itself: the opacity of SwiftUI would leave the page to VoiceOver.
    let isHidden: Bool
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ web: WKWebView, context: Context) { web.isHidden = isHidden }
}

/// The card that has just been downloaded, before it goes anywhere.
private struct EagleCardSkinPictureView: View {
    let image: UIImage
    let apply: () -> Void
    /// Only for one that was already kept.
    let remove: (() -> Void)?
    /// Read-only: it only decides between Apply and Prepare, like the Card screen.
    @ObservedObject private var access = EagleWalletCardAccess.live
    @State private var showsAccessHelp = false

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(spacing: 0) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .clipShape(outline)
                .overlay { outline.strokeBorder(Color.primary.opacity(0.14), lineWidth: 1) }
                .padding(.horizontal, 24)
                .padding(.top, 34)
                .accessibilityLabel(EagleLocalization.text(en: "Downloaded card", es: "Tarjeta descargada"))
            Spacer(minLength: 12)
            EagleApplyBar(ready: access.canMutate || access.providerIdentifier != "darksword") {
                if access.canMutate {
                    Button(action: apply) {
                        Text(EagleLocalization.text(en: "Apply design", es: "Aplicar diseño")).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(EagleApplyButtonStyle())
                } else {
                    if showsAccessHelp {
                        Text(EagleLocalization.text(
                            en: "Configure file access in Compatibility, then return to Card. Eagle must verify your exact Wallet card before applying a design.",
                            es: "Configura el acceso a archivos en Compatibilidad y vuelve a Card. Eagle debe verificar tu tarjeta de Wallet antes de aplicar un diseño."
                        ))
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .eagleActionBarCard()
                    }
                    Button { showsAccessHelp.toggle() } label: {
                        Text(showsAccessHelp
                            ? EagleLocalization.text(en: "Close", es: "Cerrar")
                            : EagleLocalization.text(en: "Set up file access", es: "Configurar acceso a archivos"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(EagleApplyButtonStyle())
                }
                if let remove {
                    Button(EagleLocalization.text(en: "Delete", es: "Eliminar"), role: .destructive, action: remove)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                        .frame(minHeight: 44)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(EagleCardSkinSheet())
        .presentationDetents([.fraction((showsAccessHelp ? 0.62 : 0.5) + (remove == nil ? 0 : 0.06)), .large])
        .presentationDragIndicator(.visible)
    }
}

/// The same surface as the card on the page: solid, for the system's glass washes the button out.
private struct EagleCardSkinSheet: ViewModifier {
    private static let surface = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 22 / 255, green: 22 / 255, blue: 24 / 255, alpha: 1) : .white
    })

    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationBackground(Self.surface)
        } else {
            content.background(Self.surface.ignoresSafeArea())
        }
    }
}
