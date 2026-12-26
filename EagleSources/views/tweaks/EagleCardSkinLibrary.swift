import Combine
import CryptoKit
import SwiftUI

/// The cards that the person has downloaded, kept on this iPhone and nowhere else: if one could not be applied, or
/// was only put away for later, nobody has to download it again. Each is one file, and the same card is kept once.
final class EagleCardSkinLibrary: ObservableObject {
    struct Card: Identifiable, Equatable {
        let id: String
        var file: URL { EagleCardSkinLibrary.folder.appendingPathComponent(id) }
    }

    static let shared = EagleCardSkinLibrary()

    /// The last one downloaded, first.
    @Published private(set) var cards: [Card] = []

    private init() { refresh() }

    func refresh() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles
        )) ?? []
        cards = files.filter { $0.pathExtension == "png" }
            .map { ($0.lastPathComponent, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate) }
            .sorted { ($0.1 ?? .distantPast) > ($1.1 ?? .distantPast) }
            .map { Card(id: $0.0) }
    }

    func remove(_ card: Card) {
        try? FileManager.default.removeItem(at: card.file)
        refresh()
    }

    nonisolated static let folder = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("EagleCardSkin", isDirectory: true)

    /// Its name comes from what is in it. It can be downloaded again, so it takes no room in the iCloud backup.
    nonisolated static func keep(_ data: Data) {
        var folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        let name = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
        try? data.write(to: folder.appendingPathComponent(name + ".png"), options: .atomic)
    }
}

/// The downloaded cards, two in a row like on the site.
struct EagleCardSkinDownloads: View {
    @ObservedObject var library: EagleCardSkinLibrary
    let open: (EagleCardSkinLibrary.Card) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 2), spacing: 14) {
                ForEach(Array(library.cards.enumerated()), id: \.element.id) { index, card in
                    Button { open(card) } label: { EagleCardSkinFace(file: card.file) }
                        .buttonStyle(EaglePressableStyle())
                        .accessibilityLabel(EagleLocalization.text(en: "Downloaded card", es: "Tarjeta descargada"))
                        .accessibilityValue("\(index + 1) / \(library.cards.count)")
                        .contextMenu {
                            Button(role: .destructive) { library.remove(card) } label: {
                                Label(EagleLocalization.text(en: "Delete", es: "Eliminar"), systemImage: "trash")
                            }
                        }
                }
            }
            .padding(16)
        }
        .overlay {
            if library.cards.isEmpty {
                EagleGalleryNotice(message: EagleLocalization.text(en: "No downloaded cards", es: "No hay tarjetas descargadas"))
            }
        }
    }
}

private struct EagleCardSkinFace: View {
    let file: URL
    @State private var image: UIImage?

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Color(uiColor: .secondarySystemBackground)
            .aspectRatio(EagleCardStage.ratio, contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipShape(outline)
            .overlay { outline.strokeBorder(Color.primary.opacity(0.14), lineWidth: 1) }
            .contentShape(outline)
            .task(id: file) {
                // Only as large as it is seen: the file is much larger.
                image = await UIImage(contentsOfFile: file.path)?.byPreparingThumbnail(ofSize: CGSize(width: 640, height: 404))
            }
    }
}
