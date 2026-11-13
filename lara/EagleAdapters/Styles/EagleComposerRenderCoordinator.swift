import Combine
import CoreGraphics
import Foundation

@MainActor
final class EagleComposerRenderCoordinator: ObservableObject {
    typealias Render = @Sendable (
        EagleComposerAnalysis, EagleComposerIntensity, CGSize
    ) throws -> EagleCompositionAssets

    @Published private(set) var composition: EagleCompositionAssets?
    private let render: Render
    private var latestRequest: UUID?

    init(render: @escaping Render = { analysis, intensity, size in
        try EagleCompositionRenderer.render(analysis: analysis, intensity: intensity, wallpaperSize: size)
    }) {
        self.render = render
    }

    func rebuild(
        from analysis: EagleComposerAnalysis,
        intensity: EagleComposerIntensity,
        wallpaperSize: CGSize,
        onError: @escaping @MainActor @Sendable (Error) -> Void
    ) {
        let request = UUID()
        latestRequest = request
        composition = nil
        let render = self.render

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try render(analysis, intensity, wallpaperSize) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.latestRequest == request else { return }
                switch result {
                case .success(let composition):
                    self.composition = composition
                case .failure(let error):
                    onError(error)
                }
            }
        }
    }
}
