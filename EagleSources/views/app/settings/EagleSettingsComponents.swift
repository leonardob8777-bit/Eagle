import SwiftUI

extension View {
    /// Settings and what looks like it: Eagle's cracks over black, and the rows close together, so that all of it
    /// is there at once. A page opened from it has no Close of its own. Appearance only.
    func eagleSettingsList(title: String, dismiss: DismissAction? = nil) -> some View {
        self
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 44)
            .modifier(EagleSettingsSpacing(top: 4))
            .background {
                ZStack {
                    Color.black
                    EagleSettingsCracks()
                }
                .ignoresSafeArea()
            }
            .toolbarBackground(Color.black, for: .navigationBar)
            .toolbarBackground(eagleSettingsBarVisibility, for: .navigationBar)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let dismiss {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            dismiss()
                        } label: {
                            Text(EagleLocalization.text(en: "Close", es: "Cerrar"))
                                .foregroundStyle(.primary)
                        }
                    }
                }
            }
    }
}

/// On iOS 26 the navigation bar keeps no black band of its own: the list slides under the title and Close behind
/// the system's soft edge instead of being cut by a straight line. Earlier systems keep the bar.
private var eagleSettingsBarVisibility: Visibility {
    if #available(iOS 26.0, *) { return .hidden }
    return .automatic
}

/// The groups close together, and how far from the title they start where the list decides it.
struct EagleSettingsSpacing: ViewModifier {
    var top: CGFloat?

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            if let top {
                content.listSectionSpacing(14).contentMargins(.top, top, for: .scrollContent)
            } else {
                content.listSectionSpacing(14)
            }
        } else {
            content
        }
    }
}

/// The name of a row, in its own words and nothing else, with what it does under it where that is not clear.
struct SettingsRowLabel: View {
    let title: String
    var detail: String?

    init(_ title: String, detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .fontWeight(.medium)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Something and how it is, told by a word and by a colour next to it.
struct EagleStatusCell: View {
    let title: String
    let value: String
    /// None for what is neither well nor badly.
    var color: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            HStack(spacing: 7) {
                if let color {
                    Circle()
                        .fill(color)
                        .frame(width: 8, height: 8)
                }
                Text(value)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}
