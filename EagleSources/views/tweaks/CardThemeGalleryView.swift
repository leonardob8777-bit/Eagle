import SwiftUI

/// Presentation only. CardView remains the single owner of Wallet writes,
/// first-copy backups, cache invalidation and restoration.
struct CardThemeGalleryView: View {
    let currentImage: UIImage?
    let activeThemeID: String?
    let hasOriginalBackup: Bool
    let onApply: (EagleWalletTheme) -> Void
    let onRestoreOriginal: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedThemeID: String?
    @State private var category: EagleWalletThemeCategory?
    @State private var favoritesOnly = false
    @State private var favoriteIDs: Set<String> = []

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    private var selectedTheme: EagleWalletTheme? {
        EagleWalletTheme.catalog.first { $0.id == selectedThemeID }
    }

    private var visibleThemes: [EagleWalletTheme] {
        EagleWalletTheme.catalog.filter { theme in
            (category == nil || theme.category == category) &&
            (!favoritesOnly || favoriteIDs.contains(theme.id))
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    preview

                    HStack {
                        Text(EagleLocalization.text(en: "Card themes", es: "Temas de tarjeta"))
                            .font(.title3.bold())
                        Spacer()
                        Button {
                            favoritesOnly.toggle()
                        } label: {
                            Label(EagleLocalization.text(en: "Favorites", es: "Favoritos"),
                                  systemImage: favoritesOnly ? "heart.fill" : "heart")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .tint(favoritesOnly ? .pink : .secondary)
                    }

                    categoryPicker

                    if visibleThemes.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "heart")
                                .font(.system(size: 30))
                                .foregroundStyle(.secondary)
                            Text(EagleLocalization.text(en: "No favorite themes yet", es: "Aún no hay temas favoritos"))
                                .font(.headline)
                            Text(EagleLocalization.text(
                                en: "Tap a heart on a theme to save it here.",
                                es: "Toca el corazón de un tema para guardarlo aquí."
                            ))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity, minHeight: 140)
                    } else {
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(visibleThemes) { theme in
                                themeTile(theme)
                            }
                        }
                    }

                    if hasOriginalBackup {
                        Button(role: .destructive) {
                            dismiss()
                            onRestoreOriginal()
                        } label: {
                            Label(EagleLocalization.text(en: "Restore original card design", es: "Restaurar diseño original"),
                                  systemImage: "arrow.uturn.backward")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .padding(.top, 8)
                    }
                }
                .padding(20)
            }
            .eagleScreenBackdrop()
            .navigationTitle(EagleLocalization.text(en: "Card Theme Gallery", es: "Galería de tarjetas"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(EagleLocalization.text(en: "Done", es: "Listo")) { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let selectedTheme {
                    Button {
                        dismiss()
                        onApply(selectedTheme)
                    } label: {
                        Text(EagleLocalization.text(en: "Apply design", es: "Aplicar diseño"))
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(.regularMaterial)
                }
            }
            .onAppear { favoriteIDs = EagleWalletThemeSelection().favorites() }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(selectedTheme?.title ?? EagleLocalization.text(en: "Current design", es: "Diseño actual"))
                        .font(.headline)
                    Text(selectedTheme?.category.title ?? EagleLocalization.text(
                        en: "Your Wallet card", es: "Tu tarjeta de Wallet"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let selectedTheme, selectedTheme.id == activeThemeID {
                    Label(EagleLocalization.text(en: "Active", es: "Activo"), systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }

            Group {
                if let selectedTheme {
                    Image(uiImage: EagleWalletThemeArtwork.thumbnail(for: selectedTheme))
                        .resizable()
                        .scaledToFill()
                } else if let currentImage {
                    Image(uiImage: currentImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        Color(uiColor: .tertiarySystemFill)
                        Image(systemName: "creditcard.fill")
                            .font(.system(size: 42))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(1.586, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 1)
            }

            if selectedTheme != nil {
                Button(EagleLocalization.text(en: "View current design", es: "Ver diseño actual")) {
                    selectedThemeID = nil
                }
                .font(.subheadline)
            } else {
                Text(EagleLocalization.text(
                    en: "Select a theme below to preview it before applying.",
                    es: "Selecciona un tema para verlo antes de aplicarlo."
                ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var categoryPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryButton(nil, title: EagleLocalization.text(en: "All", es: "Todos"))
                ForEach(EagleWalletThemeCategory.allCases) { option in
                    categoryButton(option, title: option.title)
                }
            }
        }
    }

    private func categoryButton(_ option: EagleWalletThemeCategory?, title: String) -> some View {
        Button(title) { category = option }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.bordered)
            .tint(category == option ? .primary : .secondary)
            .controlSize(.small)
    }

    private func themeTile(_ theme: EagleWalletTheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                Button {
                    selectedThemeID = theme.id
                } label: {
                    Image(uiImage: EagleWalletThemeArtwork.thumbnail(for: theme))
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .aspectRatio(1.586, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(selectedThemeID == theme.id ? Color.accentColor : .clear,
                                              lineWidth: 3)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(theme.title)

                Button {
                    let favorite = !favoriteIDs.contains(theme.id)
                    EagleWalletThemeSelection().setFavorite(favorite, themeID: theme.id)
                    favoriteIDs = EagleWalletThemeSelection().favorites()
                } label: {
                    Image(systemName: favoriteIDs.contains(theme.id) ? "heart.fill" : "heart")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(favoriteIDs.contains(theme.id) ? .pink : .white)
                        .frame(width: 38, height: 38)
                        .background(.black.opacity(0.35), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(favoriteIDs.contains(theme.id)
                    ? EagleLocalization.text(en: "Remove from favorites", es: "Quitar de favoritos")
                    : EagleLocalization.text(en: "Add to favorites", es: "Añadir a favoritos"))
                .padding(5)
            }

            HStack(spacing: 4) {
                Text(theme.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 2)
                if theme.id == activeThemeID {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityLabel(EagleLocalization.text(en: "Active", es: "Activo"))
                }
            }
            Text(theme.category.title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
