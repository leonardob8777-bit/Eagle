import Combine

/// Compatibility adapter for the Card gallery while third-party artwork has no
/// documented redistribution rights. The ten original themes render locally.
/// No catalog or image is fetched, cached, displayed, or applied from the web.
@MainActor
final class EagleCardThemeStore: ObservableObject {
    static let shared = EagleCardThemeStore()

    @Published private(set) var isLoading = false
    @Published private(set) var lastLoadFailed = true

    func refresh(force: Bool = false) async {}
}
