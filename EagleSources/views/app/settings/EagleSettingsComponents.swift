import SwiftUI

extension View {
    func eagleSettingsList(title: String, dismiss: DismissAction) -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(Color.black.ignoresSafeArea())
            .toolbarBackground(Color.black, for: .navigationBar)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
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

/// An iOS Settings-style row: a small icon tile and the title.
struct SettingsRowLabel: View {
    let title: String
    let systemImage: String

    init(_ title: String, systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(systemImage: systemImage)
            Text(title)
                .foregroundStyle(.primary)
        }
    }
}

/// Flat tile with the symbol in black or white, like Eagle's own mark.
struct SettingsIcon: View {
    let systemImage: String
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.47, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: size, height: size)
            .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
            .accessibilityHidden(true)
    }
}
