import Combine
import SwiftUI
import UIKit

// What "Hide Island & Dock Background" and "App Name Color" show: the person's own iPhone seen from close, with the icons of
// their apps, melting into Eagle's backdrop where it is not needed. Appearance only: it reads nothing but icons.

/// One end of an iPhone, as wide as it is given: its top or its bottom. The rest of it melts away.
struct EaglePhoneEnd<Screen: View>: View {
    let edge: VerticalEdge
    var wallpaper = EagleHomeWallpaper.colour
    /// How much of it is there before it starts to melt, in points of a 393 pt iPhone.
    let solid: CGFloat
    /// What is on its screen, given how large it is next to a 393 pt iPhone.
    @ViewBuilder let screen: (CGFloat) -> Screen

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width, scale = width / 393
            let alignment: Alignment = edge == .top ? .top : .bottom
            EagleDeviceFrame {
                wallpaper
                    .overlay(alignment: alignment) { screen(scale) }
            }
            .frame(width: width)
            .fixedSize()
            .frame(width: width, height: proxy.size.height, alignment: alignment)
            .mask { fade(from: solid * scale / max(proxy.size.height, 1)) }
        }
        .accessibilityHidden(true)
    }

    private func fade(from start: CGFloat) -> LinearGradient {
        let start = min(start, 0.75)
        return LinearGradient(
            stops: (0...16).map { step in
                let part = CGFloat(step) / 16
                return .init(color: .black.opacity(1 - part * part * (3 - 2 * part)), location: start + (1 - start) * part)
            },
            startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top
        )
    }
}

/// The iPhone's own wallpaper, from below its darkest part: the Island is black.
enum EagleHomeWallpaper: View {
    case colour
    /// In black and white, and with little of the other one: names of any colour read over it.
    case black, white

    var body: some View {
        GeometryReader { proxy in
            Group {
                if self == .colour {
                    picture(.light, proxy.size)
                } else {
                    ZStack {
                        picture(.light, proxy.size)
                            .saturation(0)
                            .overlay { Color.white.opacity(0.5) }
                        picture(.dark, proxy.size)
                            .saturation(0)
                            .overlay { Color.black.opacity(0.5) }
                            .opacity(self == .black ? 1 : 0)
                    }
                }
            }
            .scaleEffect(1.25, anchor: .bottom)
        }
    }

    private func picture(_ scheme: ColorScheme, _ size: CGSize) -> some View {
        Image("solarium")
            .resizable()
            .scaledToFill()
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, scheme)
    }
}

/// The system's Island over the iPhone's two openings, which are what is left of it once it is hidden.
struct EaglePhoneIsland: View {
    var hidden = false
    let scale: CGFloat

    var body: some View {
        EagleIslandCutouts(capsule: CGSize(width: 134 * scale, height: 44 * scale))
            .overlay {
                Capsule(style: .continuous)
                    .fill(.black)
                    .frame(width: 126 * scale, height: 37.33 * scale)
                    .opacity(hidden ? 0 : 1)
            }
            .padding(.top, 8 * scale)
    }
}

/// The iPhone's Dock with four apps, with or without its background.
struct EaglePhoneDock: View {
    var hidden = false
    let scale: CGFloat
    @ObservedObject private var apps = EagleHomeApps.shared

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 36 * scale, style: .continuous)
        HStack(spacing: 0) {
            ForEach(apps.dock) { app in
                EagleHomeAppIcon(app: app, size: 62 * scale)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 8 * scale)
        .frame(height: 94 * scale)
        .background {
            shape.fill(.ultraThinMaterial)
                .overlay { shape.strokeBorder(.white.opacity(0.22), lineWidth: 1) }
                .environment(\.colorScheme, .light)
                .opacity(hidden ? 0 : 1)
        }
        .padding(.horizontal, 12 * scale)
        .padding(.bottom, 12 * scale)
    }
}

/// Two rows of apps, with their names in this colour.
struct EaglePhoneNames: View {
    let color: Color
    /// A light colour takes the shadow the system gives the names over a dark wallpaper.
    let isLight: Bool
    let scale: CGFloat
    @ObservedObject private var apps = EagleHomeApps.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 4), spacing: 24 * scale
        ) {
            ForEach(Array(apps.page.enumerated()), id: \.element.id) { index, app in
                VStack(spacing: 6 * scale) {
                    EagleHomeAppIcon(app: app, size: 64 * scale)
                    Text(app.name)
                        .font(.system(size: 13 * scale, weight: .medium))
                        .foregroundStyle(color)
                        .shadow(color: .black.opacity(isLight ? 0.4 : 0), radius: 1.5, y: 0.5)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        // The new colour goes over them one after another.
                        .animation(
                            reduceMotion ? nil : .easeInOut(duration: 0.22).delay(Double(index) * 0.035), value: color
                        )
                }
            }
        }
        .padding(.horizontal, 14 * scale)
    }
}

private struct EagleHomeAppIcon: View {
    let app: EagleHomeApps.App
    let size: CGFloat

    var body: some View {
        Group {
            if let icon = app.icon {
                Image(uiImage: icon).resizable().interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: size * 0.235, style: .continuous)
                    .fill(app.tint.gradient)
                    .overlay {
                        Image(systemName: app.symbol)
                            .font(.system(size: size * 0.46, weight: .medium))
                            .foregroundStyle(.white)
                    }
            }
        }
        .frame(width: size, height: size)
    }
}

/// Apps the person has, with the icons iOS shows on their Home Screen. Where iOS gives none, a drawn one.
@MainActor
final class EagleHomeApps: ObservableObject {
    static let shared = EagleHomeApps()

    struct App: Identifiable {
        let id: String
        let english: String
        let spanish: String
        let symbol: String
        let tint: Color
        var icon: UIImage?

        var name: String { EagleLocalization.text(en: english, es: spanish) }
    }

    /// Empty for an instant, the first time.
    @Published private(set) var dock: [App] = []
    @Published private(set) var page: [App] = []

    private static let all = [
        App(id: "com.apple.MobileSMS", english: "Messages", spanish: "Mensajes", symbol: "message.fill", tint: .green),
        App(id: "com.apple.mobilesafari", english: "Safari", spanish: "Safari", symbol: "safari.fill", tint: .blue),
        App(id: "com.apple.Music", english: "Music", spanish: "Música", symbol: "music.note", tint: .pink),
        App(id: "com.apple.camera", english: "Camera", spanish: "Cámara", symbol: "camera.fill", tint: .gray),
        App(id: "com.apple.mobileslideshow", english: "Photos", spanish: "Fotos", symbol: "photo.fill", tint: .orange),
        App(id: "com.apple.Maps", english: "Maps", spanish: "Mapas", symbol: "map.fill", tint: .teal),
        App(id: "com.apple.weather", english: "Weather", spanish: "Tiempo", symbol: "cloud.sun.fill", tint: .cyan),
        App(id: "com.apple.Preferences", english: "Settings", spanish: "Ajustes", symbol: "gearshape.fill", tint: .gray),
        // For those who removed any of the ones above.
        App(id: "com.apple.mobilecal", english: "Calendar", spanish: "Calendario", symbol: "calendar", tint: .red),
        App(id: "com.apple.reminders", english: "Reminders", spanish: "Recordatorios", symbol: "checklist", tint: .blue),
        App(id: "com.apple.Health", english: "Health", spanish: "Salud", symbol: "heart.fill", tint: .pink)
    ]
    private static let phone =
        App(id: "com.apple.mobilephone", english: "Phone", spanish: "Teléfono", symbol: "phone.fill", tint: .green)

    private init() {
        let ids = ([Self.phone] + Self.all).map(\.id)
        Task {
            let icons = await Task.detached(priority: .userInitiated) { EagleHomeIconReader.icons(of: ids) }.value
            func pick(_ order: [App], _ count: Int) -> [App] {
                let apps = order.map { app in
                    var app = app
                    app.icon = icons[app.id]
                    return app
                }
                return Array((apps.filter { $0.icon != nil } + apps.filter { $0.icon == nil }).prefix(count))
            }
            // Phone, Safari, Messages and Music, as an iPhone comes.
            dock = pick([Self.phone, Self.all[1], Self.all[0], Self.all[2], Self.all[4], Self.all[5]], 4)
            page = pick(Self.all, 8)
        }
    }
}

/// Asks iOS for the icon of an app, the way SpringBoard's own search does. For one that is not installed it gives
/// a blank one, which is left out.
private enum EagleHomeIconReader {
    private typealias Reader = @convention(c) (AnyObject, Selector, NSString, Int32, CGFloat) -> Unmanaged<UIImage>?

    nonisolated static func icons(of ids: [String]) -> [String: UIImage] {
        let selector = NSSelectorFromString("_applicationIconImageForBundleIdentifier:format:scale:")
        guard UIImage.responds(to: selector), let method = class_getClassMethod(UIImage.self, selector) else { return [:] }
        let read = unsafeBitCast(method_getImplementation(method), to: Reader.self)
        // 2 is the size of the Home Screen.
        func icon(_ id: String) -> UIImage? {
            read(UIImage.self, selector, id as NSString, 2, 3)?.takeUnretainedValue()
        }
        func pixels(_ image: UIImage?) -> CFData? { image?.cgImage?.dataProvider?.data }
        let blank = pixels(icon("app.eagle.not.installed"))
        var icons: [String: UIImage] = [:]
        for id in ids {
            guard let image = icon(id), let own = pixels(image), blank == nil || own != blank else { continue }
            icons[id] = image
        }
        return icons
    }
}

extension View {
    /// Prepare on a sheet of its own, for a screen whose bar only has its button.
    func eaglePrepareSheet(isPresented: Binding<Bool>) -> some View {
        modifier(EaglePrepareSheetPresenter(isPresented: isPresented))
    }
}

private struct EaglePrepareSheetPresenter: ViewModifier {
    @Binding var isPresented: Bool
    @State private var requestID = UUID()

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented, onDismiss: { requestID = UUID() }) {
            EaglePrepareSheet(requestID: requestID).id(requestID)
        }
    }
}

private struct EaglePrepareSheet: View {
    let requestID: UUID
    @ObservedObject private var access = EagleAccessManager.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView { EagleAccessView(compact: true, autoStartRequest: requestID) { dismiss() }.padding(20) }
                .eagleScreenBackdrop()
                .navigationTitle(EagleLocalization.text(en: "Prepare Eagle", es: "Preparar Eagle"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(EagleLocalization.text(en: "Done", es: "Listo")) { dismiss() }
                            .disabled(access.dsrunning || access.vfsrunning || access.sbxrunning)
                    }
                }
        }
        // How it goes, and what went wrong, is only told here.
        .interactiveDismissDisabled(access.dsrunning || access.vfsrunning || access.sbxrunning)
    }
}

/// The bar's button until Eagle is prepared or, where it cannot be, what this iPhone allows.
struct EaglePrepareBarButton: View {
    @Binding var showsPrepare: Bool
    @ObservedObject private var prepareAvailability = EaglePrepareAvailability.shared

    var body: some View {
        let supported = prepareAvailability.presentation.canAttemptPrepare
        Button { showsPrepare = true } label: {
            Text(prepareAvailability.isChecking
                ? EagleLocalization.text(en: "Checking compatibility…", es: "Comprobando compatibilidad…")
                : supported
                    ? EagleLocalization.text(en: "Prepare Eagle", es: "Preparar Eagle")
                    : prepareAvailability.canRetryMetadata
                        ? EagleLocalization.text(en: "Retry compatibility", es: "Reintentar compatibilidad")
                        : EagleLocalization.text(en: "Preview only on this iOS", es: "Solo vista previa en este iOS"))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(EagleApplyButtonStyle())
        .disabled(!prepareAvailability.canRequestPrepare)
    }
}
