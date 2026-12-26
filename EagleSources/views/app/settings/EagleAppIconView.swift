import Combine
import SwiftUI
import UIKit

/// The icon Eagle wears on the home screen: what is behind the eagle and, where that is plain, whether the eagle is
/// white, black or follows the system. Each is an icon of its own in media.xcassets; the crack that follows the
/// system is the main one, which iOS knows by no name. Appearance only.
struct EagleAppIcon: Equatable {
    enum Design: String, CaseIterable, Identifiable {
        case crack = "Crack"
        case classic = "Classic"
        case leaves = "Leaves"
        case galaxy = "Galaxy"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .crack: return EagleLocalization.text(en: "Crack", es: "Grieta")
            case .classic: return EagleLocalization.text(en: "Classic", es: "Clásico")
            case .leaves: return EagleLocalization.text(en: "Leaves", es: "Hojas")
            case .galaxy: return EagleLocalization.text(en: "Galaxy", es: "Galaxia")
            }
        }

        /// A photo keeps its own colours, and the eagle over it is always white.
        var hasEagleChoice: Bool { self == .crack || self == .classic }
    }

    enum Eagle: String, Identifiable {
        case automatic = ""
        case white = "White"
        case black = "Black"

        var id: String { rawValue }

        /// Icons with a light and a dark look came with iOS 18. Before it, following the system is not a choice.
        static var choices: [Eagle] {
            if #available(iOS 18.0, *) { return [.automatic, .white, .black] }
            return [.white, .black]
        }

        var title: String {
            switch self {
            case .automatic: return EagleLocalization.text(en: "Automatic", es: "Automática")
            case .white: return EagleLocalization.text(en: "White", es: "Blanca")
            case .black: return EagleLocalization.text(en: "Black", es: "Negra")
            }
        }
    }

    var design: Design
    var eagle: Eagle

    /// What iOS calls it. None for the main icon.
    var name: String? {
        let name = "AppIcon" + (design == .crack ? "" : design.rawValue) + (design.hasEagleChoice ? eagle.rawValue : "")
        return name == "AppIcon" ? nil : name
    }

    /// The one iOS says it is wearing. Where nothing follows the system, the icon that would shows its black eagle.
    @MainActor static var worn: EagleAppIcon {
        let name = UIApplication.shared.alternateIconName
        let all = Design.allCases.flatMap { design in
            [Eagle.automatic, .white, .black].map { EagleAppIcon(design: design, eagle: $0) }
        }
        var icon = all.first { $0.name == name } ?? EagleAppIcon(design: .crack, eagle: .automatic)
        if !Eagle.choices.contains(icon.eagle) { icon.eagle = .black }
        return icon
    }
}

/// Changes the icon, one change at a time: what is chosen shows at once, and if iOS refuses it, the icon it kept
/// comes back.
@MainActor
final class EagleAppIconStore: ObservableObject {
    static let shared = EagleAppIconStore()

    @Published private(set) var icon = EagleAppIcon.worn
    private var isChanging = false

    var isSupported: Bool { UIApplication.shared.supportsAlternateIcons }

    func choose(_ choice: EagleAppIcon) {
        guard isSupported, choice != icon else { return }
        icon = choice
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        guard !isChanging else { return }
        isChanging = true
        Task {
            // Whatever was chosen last, also if it was while iOS was still busy with the one before.
            var asked: EagleAppIcon?
            while asked != icon {
                let next = icon
                asked = next
                do {
                    try await UIApplication.shared.setAlternateIconName(next.name)
                } catch {
                    guard next == icon else { continue }
                    icon = .worn
                    asked = icon
                    Alertinator.shared.alert(
                        title: EagleLocalization.text(en: "The icon did not change", es: "El icono no cambió"),
                        body: error.localizedDescription,
                        showCancel: true
                    )
                }
            }
            isChanging = false
        }
    }
}

/// One of the icons as the home screen shows it. The one that follows the system is the look the system has now,
/// whatever Eagle's own appearance is.
struct EagleAppIconArt: View {
    let icon: EagleAppIcon
    let side: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var systemIsDark = Self.systemIsDark

    private static var systemIsDark: Bool { UIScreen.main.traitCollection.userInterfaceStyle == .dark }

    private var isWhite: Bool {
        switch icon.eagle {
        case .automatic: return systemIsDark
        case .white: return true
        case .black: return false
        }
    }

    var body: some View {
        ZStack {
            if icon.design.hasEagleChoice {
                art("Black")
                art("White")
                    .clipShape(EagleAppIconCut(share: isWhite ? 1 : 0))
            } else {
                art("")
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        // A black icon over black still has a shape.
        .overlay(shape.strokeBorder(Color.white.opacity(0.13), lineWidth: 0.75))
        .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.86), value: isWhite)
        // Eagle keeps its own appearance, so nothing else tells it that the system changed.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            systemIsDark = Self.systemIsDark
        }
        .accessibilityHidden(true)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
    }

    private func art(_ eagle: String) -> some View {
        Image("EagleIcon\(icon.design.rawValue)\(eagle)")
            .resizable()
            .interpolation(.high)
    }
}

/// How much of the icon, from its left, is the one with the white eagle: one takes over the other along the cut of
/// Eagle's icons.
private struct EagleAppIconCut: Shape {
    var share: CGFloat

    var animatableData: CGFloat {
        get { share }
        set { share = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let lean = rect.width * 37.3 / 69
        let top = rect.minX + (rect.width + lean) * share, bottom = top - lean
        return Path { path in
            path.move(to: CGPoint(x: rect.minX - lean, y: rect.minY))
            path.addLine(to: CGPoint(x: top, y: rect.minY))
            path.addLine(to: CGPoint(x: bottom, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX - lean, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

/// Settings › Eagle icon: the four of them and, for the plain ones, the colour of the eagle. A tap changes it on the
/// home screen.
struct EagleAppIconView: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ObservedObject private var store = EagleAppIconStore.shared

    private var eagle: Binding<EagleAppIcon.Eagle> {
        Binding(
            get: { store.icon.eagle },
            set: { store.choose(EagleAppIcon(design: store.icon.design, eagle: $0)) }
        )
    }

    var body: some View {
        List {
            Section {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 20) {
                    ForEach(EagleAppIcon.Design.allCases) { design in
                        choice(design)
                    }
                }
                .padding(.vertical, 12)
            }
            .listRowBackground(Color.eagleSettingsCard(opaque: reduceTransparency))

            if !store.isSupported {
                Section {
                } footer: {
                    Text(EagleLocalization.text(
                        en: "iOS does not let this copy of Eagle change its icon.",
                        es: "iOS no permite que esta copia de Eagle cambie su icono."
                    ))
                }
            } else if store.icon.design.hasEagleChoice {
                eagleSection
            }
        }
        .disabled(!store.isSupported)
        .eagleSettingsList(title: EagleLocalization.text(en: "Eagle icon", es: "Icono de Eagle"))
    }

    private var eagleSection: some View {
        Section {
            Picker(EagleLocalization.text(en: "Eagle colour", es: "Color del águila"), selection: eagle) {
                ForEach(EagleAppIcon.Eagle.choices) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.vertical, 4)
        } footer: {
            if store.icon.eagle == .automatic {
                Text(EagleLocalization.text(
                    en: "Automatic follows your home screen: black eagle in light, white eagle in dark.",
                    es: "Automática sigue a tu pantalla de inicio: águila negra en claro y blanca en oscuro."
                ))
            }
        }
        .listRowBackground(Color.eagleSettingsCard(opaque: reduceTransparency))
    }

    private func choice(_ design: EagleAppIcon.Design) -> some View {
        let isWorn = store.icon.design == design
        return Button {
            store.choose(EagleAppIcon(design: design, eagle: store.icon.eagle))
        } label: {
            VStack(spacing: 10) {
                EagleAppIconArt(icon: EagleAppIcon(design: design, eagle: store.icon.eagle), side: 116)
                Text(design.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isWorn ? Color(uiColor: .systemBackground) : Color.primary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(isWorn ? 1 : 0), in: Capsule())
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableCardButtonStyle())
        .accessibilityLabel(design.title)
        .accessibilityAddTraits(isWorn ? .isSelected : [])
    }
}
