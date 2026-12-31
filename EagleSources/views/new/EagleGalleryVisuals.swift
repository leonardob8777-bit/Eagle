import SwiftUI
import UIKit

// The pieces Island Gallery and Dock Gallery share, so both read as the same screen as Aura Studio: the
// chosen artwork on a stage that stays put, and below it a wall of artwork to browse by colour.
// Appearance only: what is shown, chosen, liked or applied is decided by each gallery.

/// The colours a gallery can be browsed by, from each artwork's own colour in the catalogue.
enum EagleGalleryColor: CaseIterable, Identifiable {
    case red, orange, yellow, green, blue, purple, pink, mono

    var id: Self { self }

    init(red: Int32, green: Int32, blue: Int32) {
        let (r, g, b) = (Double(red), Double(green), Double(blue))
        let high = max(r, g, b), range = high - min(r, g, b)
        guard high >= 41, range >= high * 0.22 else {
            self = .mono
            return
        }
        let sixth = high == r ? (g - b) / range : high == g ? 2 + (b - r) / range : 4 + (r - g) / range
        switch (sixth < 0 ? sixth + 6 : sixth) * 60 {
        case 14..<42: self = .orange
        case 42..<68: self = .yellow
        case 68..<165: self = .green
        case 165..<250: self = .blue
        case 250..<290: self = .purple
        case 290..<345: self = .pink
        default: self = .red
        }
    }

    var title: String {
        switch self {
        case .red: return EagleLocalization.text(en: "Red", es: "Rojo")
        case .orange: return EagleLocalization.text(en: "Orange", es: "Naranja")
        case .yellow: return EagleLocalization.text(en: "Yellow", es: "Amarillo")
        case .green: return EagleLocalization.text(en: "Green", es: "Verde")
        case .blue: return EagleLocalization.text(en: "Blue", es: "Azul")
        case .purple: return EagleLocalization.text(en: "Purple", es: "Morado")
        case .pink: return EagleLocalization.text(en: "Pink", es: "Rosa")
        case .mono: return EagleLocalization.text(en: "Black and white", es: "Blanco y negro")
        }
    }

    var fill: AnyShapeStyle {
        switch self {
        case .red: return AnyShapeStyle(Color(red: 1.00, green: 0.20, blue: 0.20))
        case .orange: return AnyShapeStyle(Color(red: 1.00, green: 0.55, blue: 0.10))
        case .yellow: return AnyShapeStyle(Color(red: 1.00, green: 0.84, blue: 0.10))
        case .green: return AnyShapeStyle(Color(red: 0.20, green: 0.82, blue: 0.35))
        case .blue: return AnyShapeStyle(Color(red: 0.10, green: 0.52, blue: 1.00))
        case .purple: return AnyShapeStyle(Color(red: 0.55, green: 0.28, blue: 1.00))
        case .pink: return AnyShapeStyle(Color(red: 1.00, green: 0.28, blue: 0.65))
        case .mono: return AnyShapeStyle(LinearGradient(
            colors: [.white, Color(white: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing
        ))
        }
    }
}

/// A gallery screen: the stage and the filters stay put and only the wall scrolls, so nothing is ever far
/// away. On a short screen the filters go with the wall, and everything does with the largest text or in
/// landscape, where nothing fixed would fit.
struct EagleGalleryLayout<Stage: View, Filters: View, Wall: View>: View {
    /// While a name is being typed the keyboard needs the stage's room.
    let typing: Bool
    /// The height of screen from which the filters stay put.
    var pinsFiltersFrom: CGFloat = 800
    @ViewBuilder let stage: Stage
    @ViewBuilder let filters: Filters
    @ViewBuilder let wall: Wall
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// With the largest text and in landscape the stage goes with the wall.
    fileprivate static func pinsStage(_ textSize: DynamicTypeSize, _ height: UserInterfaceSizeClass?) -> Bool {
        !textSize.isAccessibilitySize && height != .compact
    }

    private static func fade(from start: Double, to end: Double) -> LinearGradient {
        LinearGradient(
            stops: (0...10).map { i in
                let u = Double(i) / 10
                return .init(color: .black.opacity(start + (end - start) * u * u * (3 - 2 * u)), location: u)
            },
            startPoint: .top, endPoint: .bottom
        )
    }

    var body: some View {
        let pinsStage = Self.pinsStage(textSize, height)
        let pinsFilters = pinsStage && UIScreen.main.bounds.height >= pinsFiltersFrom
        VStack(spacing: 0) {
            // Above the wall also for VoiceOver, which still finds what has scrolled up behind it.
            if pinsStage, !typing {
                stage
                    .frame(maxWidth: 640)
                    .padding(.horizontal, 20)
                    .zIndex(1)
            }
            ScrollView {
                VStack(spacing: 16) {
                    if !pinsStage, !typing { stage }
                    if !pinsFilters { filters }
                    wall
                }
                .padding(.horizontal, 20)
                // Clear of the fade above it.
                .padding(.top, pinsFilters ? 20 : 26)
                .padding(.bottom, 80)
            }
            .scrollIndicators(.hidden)
            .eagleBottomEdgeEffectHidden()
            // Results stay still under the finger: choosing one is what puts the keyboard away.
            .scrollDismissesKeyboard(.never)
            // Gone before it reaches the stage, and fainter behind the button: along with the blur, it melts
            // away with no end to be seen. The backdrop is left as it is: nothing is painted over it.
            .mask {
                GeometryReader { proxy in
                    let bars = proxy.safeAreaInsets
                    // Behind the filters, however tall they are; without the blur, only at their very end.
                    let start = pinsFilters ? max(bars.top - (reduceTransparency ? 14 : 84), 0) : 0
                    let end = pinsFilters ? bars.top + (reduceTransparency ? 14 : 32) : pinsStage ? 20 : 0
                    VStack(spacing: 0) {
                        Self.fade(from: 0, to: 1)
                            .frame(height: end - start)
                            .padding(.top, start)
                        Color.black
                        Self.fade(from: 1, to: 0.4)
                            .frame(height: 120)
                        Color.black.opacity(0.4)
                            .frame(height: max(bars.bottom - 50, 0))
                    }
                    // All that the wall takes, also behind the bars.
                    .frame(
                        width: proxy.size.width + bars.leading + bars.trailing,
                        height: proxy.size.height + bars.top + bars.bottom
                    )
                    .offset(x: -bars.leading, y: -bars.top)
                }
            }
            // The wall melts into the backdrop behind the filters.
            .safeAreaInset(edge: .top, spacing: 0) {
                if pinsFilters {
                    filters
                        .frame(maxWidth: 640)
                        .padding(.horizontal, 20)
                        .padding(.top, typing ? 0 : 14)
                        .padding(.bottom, 14)
                        .frame(maxWidth: .infinity)
                        // A finger between two colours is not for the artwork behind them.
                        .contentShape(Rectangle())
                        .background {
                            if !reduceTransparency {
                                EagleEdgeBlur(edge: .top, fade: 92, end: 40)
                                    .padding(.bottom, -36)
                                    .ignoresSafeArea(edges: .horizontal)
                            }
                        }
                }
            }
        }
        // Only the stage is up there, and its light goes past the band's end.
        .eagleTopVeilHidden(pinsStage && !typing)
    }
}

/// Previous or next with a sideways swipe over the chosen artwork. From iOS 26 on a swipe anywhere also goes
/// back, and the same finger did both: there the screen waits for this one. From its edge it still goes back.
struct EagleStageSwipe: ViewModifier {
    let step: (Int) -> Void
    private let least: CGFloat = 27

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(EagleSidewaysPan(hasBefore: true, hasAfter: true) { _ in } ended: { way in
                if let way, abs(way) >= least { step(way < 0 ? 1 : -1) }
            })
        } else {
            content.simultaneousGesture(DragGesture(minimumDistance: least).onEnded { drag in
                guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                step(drag.translation.width < 0 ? 1 : -1)
            })
        }
    }
}

/// The chosen artwork: its preview, its name and its own settings. A tap on the wall always shows here.
struct EagleGalleryStage<Preview: View, Like: View, Adjustments: View>: View {
    /// Lower on the smaller screens, where the wall needs the room.
    static var previewHeight: CGFloat {
        let screen = UIScreen.main.bounds.height
        return screen < 700 ? 116 : screen < 800 ? 136 : 164
    }

    let title: String
    /// Said under the name while the artwork is the one in use.
    let status: String?
    /// Eagle's own, with its tag under the name.
    var exclusive = false
    @Binding var adjusting: Bool
    @ViewBuilder let preview: Preview
    @ViewBuilder let like: Like
    @ViewBuilder let adjustments: Adjustments
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        let scrolls = !EagleGalleryLayout<EmptyView, EmptyView, EmptyView>.pinsStage(textSize, height)
        VStack(spacing: 0) {
            preview
                .frame(maxWidth: .infinity)
                .frame(height: Self.previewHeight - 14)
                // Room for the artwork's light.
                .padding(.bottom, 14)

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: exclusive ? 2 : 0) {
                    Text(title)
                        .font(.title3.bold())
                        .lineLimit(textSize.isAccessibilitySize ? 2 : 1)
                        .minimumScaleFactor(0.7)
                        .eagleBackdropText()
                    if status != nil || exclusive {
                        EagleExclusiveRow(exclusive: exclusive) {
                            if let status {
                                Text(status)
                                    .font(.caption)
                                    .foregroundStyle(Color.primary.opacity(0.75))
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    like
                    Button { adjusting.toggle() } label: {
                        let open = EagleLocalization.text(en: "Adjust", es: "Ajustar")
                        let close = EagleLocalization.text(en: "Done", es: "Listo")
                        // As wide as the longer word, so nothing beside it moves.
                        ZStack {
                            Text(open).opacity(adjusting ? 0 : 1).accessibilityHidden(adjusting)
                            Text(close).opacity(adjusting ? 1 : 0).accessibilityHidden(!adjusting)
                        }
                        .animation(nil, value: adjusting)
                        .eagleGalleryCapsule()
                    }
                    .buttonStyle(EaglePressableStyle(kind: .swatch))
                    .accessibilityIdentifier("gallery-adjust")
                }
                .fixedSize()
            }
            .frame(minHeight: 44)
            .padding(.leading, 4)

            if adjusting {
                VStack(spacing: 12) { adjustments }
                    .padding(.horizontal, scrolls ? 14 : 4)
                    .padding(.vertical, scrolls ? 12 : 0)
                    // Scrolling takes them over the whole backdrop, its light part and its dark one.
                    .background {
                        if scrolls {
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .fill(Color(uiColor: .secondarySystemGroupedBackground))
                        }
                    }
                    .padding(.top, 12)
            }
        }
    }
}

extension EagleGalleryLightShape {
    /// As much light as the stage has room for: the name under it has to stay readable.
    @MainActor static var scale: CGFloat { EagleGalleryStage<EmptyView, EmptyView, EmptyView>.previewHeight / 164 }

    /// From an artwork of this size, in the middle of the stage, to the sides of the screen and to the
    /// navigation bar, short of the last few points: the light is so soft that it always goes a little further.
    /// `column` is the width the stage has, and `y` how far down the person has moved the artwork.
    @MainActor static func room(for size: CGSize, in column: CGFloat, moved y: CGFloat) -> CGSize {
        let stage = EagleGalleryStage<EmptyView, EmptyView, EmptyView>.previewHeight - 14
        // The stage stops growing at 640 points; around it there are at least its 20 of margin.
        let width = column < 600 ? column + 40 : UIScreen.main.bounds.width
        return CGSize(
            width: max((width - size.width) / 2, 12),
            height: max((stage - size.height) / 2 + EagleBackdrop.contentInset - 8 + min(y, 0), 12)
        )
    }
}

/// The stage with nothing to show: it says why in the same place, so the filters below never move.
struct EagleGalleryNotice: View {
    let message: String
    var busy = false
    var actionTitle: String? = nil
    /// Only as tall as it needs: something else is on the screen too.
    var compact = false
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 14) {
            if busy { EagleRainbowSpinner(size: 20).eagleBackdropText() }
            Text(message)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .eagleBackdropText()
            if let actionTitle {
                Button(action: action) { Text(actionTitle).eagleGalleryCapsule() }
                    .buttonStyle(EaglePressableStyle(kind: .swatch))
            }
        }
        .padding(.horizontal, 20)
        .frame(
            maxWidth: .infinity,
            minHeight: compact ? nil : EagleGalleryStage<EmptyView, EmptyView, EmptyView>.previewHeight + 44
        )
    }
}

/// A shared shadow control with a clear value and a full-width slider.
struct EagleGalleryIntensityRow<Control: View>: View {
    let title: String
    let value: Double
    @ViewBuilder let slider: Control

    var body: some View {
        let percentage = Int(((value.isFinite ? min(1, max(0, value)) : 0) * 100).rounded())
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "circle.lefthalf.filled")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(title)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text("\(percentage)%")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .frame(minWidth: 38, alignment: .trailing)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.055), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(.primary.opacity(0.07), lineWidth: 0.5)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))

            VStack(spacing: 0) {
                slider
                    .tint(.primary)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                HStack {
                    Text("0%")
                    Spacer()
                    Text("100%")
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            }
        }
    }
}

/// What the wall shows: the category, and then one colour or a name.
struct EagleGalleryLibraryBar<Categories: View>: View {
    @ViewBuilder let categories: Categories
    @Binding var color: EagleGalleryColor?
    /// The colours that have something in this category.
    let colors: Set<EagleGalleryColor>
    @Binding var search: String
    @Binding var searching: Bool
    var typing: FocusState<Bool>.Binding
    let disabled: Bool
    let accessibilityPrefix: String

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                categories
                searchButton
            }
            if searching {
                searchField
            } else if colors.count > 1 {
                colorRow
            }
        }
        .disabled(disabled)
    }

    private var searchButton: some View {
        Button {
            searching.toggle()
            if searching { color = nil } else { search = "" }
        } label: {
            Image(systemName: searching ? "xmark" : "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 44)
                .eagleGalleryTab(selected: false)
        }
        .buttonStyle(EaglePressableStyle())
        .accessibilityLabel(searching
            ? EagleLocalization.text(en: "Close", es: "Cerrar")
            : EagleLocalization.text(en: "Search", es: "Buscar"))
        .accessibilityIdentifier("\(accessibilityPrefix)-search-toggle")
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            TextField(EagleLocalization.text(en: "Find a style…", es: "Busca un estilo…"), text: $search)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused(typing)
                .onAppear { typing.wrappedValue = true }
                .accessibilityIdentifier("\(accessibilityPrefix)-search")
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 44)
                }
                .accessibilityLabel(EagleLocalization.text(en: "Clear search", es: "Borrar búsqueda"))
            }
        }
        .padding(.horizontal, 14)
        .eagleGalleryTab(selected: false)
    }

    private var colorRow: some View {
        HStack(spacing: 0) {
            swatch(nil, fill: AnyShapeStyle(AngularGradient(
                colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .red],
                center: .center
            )), title: EagleLocalization.text(en: "All colors", es: "Todos los colores"))
            ForEach(EagleGalleryColor.allCases) { option in
                swatch(option, fill: option.fill, title: option.title)
                    .disabled(!colors.contains(option))
                    .opacity(colors.contains(option) ? 1 : 0.2)
            }
        }
    }

    private func swatch(_ option: EagleGalleryColor?, fill: AnyShapeStyle, title: String) -> some View {
        Button {
            guard color != option else { return }
            color = option
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            EagleColorSwatch(fill: fill, selected: color == option)
        }
        .buttonStyle(EaglePressableStyle(kind: .swatch))
        .accessibilityLabel(title)
        .accessibilityAddTraits(color == option ? .isSelected : [])
    }
}

/// An artwork's name and public heart on the wall, straight on the background like the artwork itself.
struct EagleGalleryCaption: View {
    let title: String
    let kind: EagleLikes.Kind
    let id: String
    let isLiked: Bool
    /// The one with the most likes of what the wall shows.
    let isHot: Bool
    let choose: () -> Void
    let toggleLike: () -> Void
    @ObservedObject private var likes = EagleLikes.shared

    var body: some View {
        let count = likes.count(kind, id)
        HStack(spacing: 4) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                if isHot {
                    Text("HOT")
                        .font(.caption2.weight(.heavy))
                        .tracking(0.5)
                        .foregroundStyle(EagleHotBadge.warm)
                        .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: choose)
            .accessibilityHidden(true)
            Button(action: toggleLike) {
                HStack(spacing: 4) {
                    Image(systemName: isLiked ? "heart.fill" : "heart")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isLiked ? Color.pink : .secondary)
                        .eagleSymbolPop(isLiked)
                    if count > 0 {
                        Text(count, format: .number.notation(.compactName))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize()
                .frame(minWidth: 44, minHeight: 36, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(EaglePressableStyle(kind: .swatch))
            .accessibilityLabel(isLiked
                ? EagleLocalization.text(en: "Remove like", es: "Quitar me gusta")
                : EagleLocalization.text(en: "Like", es: "Me gusta"))
            .accessibilityValue(EagleLocalization.text(en: "\(count) likes", es: "\(count) me gusta"))
        }
        .padding(.horizontal, 6)
        // Only where the wall can reach the light top of the backdrop (landscape, the largest text).
        .eagleBackdropText()
    }
}

/// What is in use now, when it is not the artwork on the stage, with the way back to the original.
struct EagleGalleryActiveRow: View {
    let status: String
    let title: String
    let disabled: Bool
    let restore: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(EagleLocalization.text(en: "Remove", es: "Quitar"), role: .destructive, action: restore)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)
                .frame(minHeight: 44)
                .disabled(disabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }
}

extension View {
    /// An option with only its text, solid like Aura Studio's Island, Dock and Icons: the chosen one in
    /// the action colours, the others on their own surface with a hairline.
    func eagleGalleryTab(selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        let ink: Color = selected ? EagleVisualTheme.actionText : .primary
        return font(.subheadline.weight(.semibold))
            // Larger, each word would shrink on its own to fit and no two would match.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(ink)
            .frame(height: 44)
            .background(selected ? EagleVisualTheme.actionFill : Color(uiColor: .secondarySystemGroupedBackground), in: shape)
            .overlay { shape.strokeBorder(ink.opacity(selected ? 0.2 : 0.08), lineWidth: 1) }
            // At once: without this, letting go of the button would fade the colours.
            .animation(nil, value: selected)
            .contentShape(Rectangle())
    }

    /// The thin edge of an artwork on the wall, in warm colours on the most liked one. Eagle's own is white and
    /// cracks. `corner` is the outline's radius.
    func eagleGalleryEdge<Outline: InsettableShape>(
        hot: Bool, exclusive: Bool = false, corner: CGFloat = .infinity, _ outline: Outline
    ) -> some View {
        overlay {
            outline.strokeBorder(
                exclusive ? AnyShapeStyle(Color.primary)
                    : hot ? AnyShapeStyle(EagleHotBadge.warm) : AnyShapeStyle(Color.primary.opacity(0.14)),
                lineWidth: hot || exclusive ? 1.5 : 1
            )
        }
        .background {
            if exclusive { EagleCracks(corner: corner) }
        }
    }

    /// Marks the chosen artwork on the wall: a ring with a gap, as on Aura Studio's colours.
    func eagleGalleryRing<Outline: InsettableShape>(_ selected: Bool, _ outline: Outline) -> some View {
        overlay {
            outline
                .inset(by: -4.5)
                .stroke(Color.primary, lineWidth: 2)
                .opacity(selected ? 1 : 0)
                .animation(nil, value: selected)
        }
    }

    /// A small action of the stage, drawn like the heart beside it.
    func eagleGalleryCapsule() -> some View {
        font(.subheadline.weight(.bold))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
            .overlay { Capsule().strokeBorder(Color.primary.opacity(0.07), lineWidth: 1) }
            .contentShape(Capsule())
    }
}
