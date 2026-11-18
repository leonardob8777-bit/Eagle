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

/// Keeps media selection order separate from the order imports happen to finish.
@MainActor
final class EagleComposerSelectionCoordinator: ObservableObject {
    @Published private(set) var isProcessing = false
    private var latestRequest: UUID?
    private var task: Task<Void, Never>?

    func cancel() {
        task?.cancel()
        task = nil
        latestRequest = nil
        isProcessing = false
    }

    func load<Value>(
        operation: @escaping @MainActor () async throws -> Value,
        onSuccess: @escaping @MainActor (Value) -> Void,
        onError: @escaping @MainActor (Error) -> Void,
        onFinish: @escaping @MainActor () -> Void
    ) {
        cancel()
        let request = UUID()
        latestRequest = request
        isProcessing = true
        task = Task { @MainActor [weak self] in
            let result: Result<Value, Error>
            do { result = .success(try await operation()) }
            catch { result = .failure(error) }
            guard let self, self.latestRequest == request, !Task.isCancelled else { return }
            self.latestRequest = nil
            self.task = nil
            self.isProcessing = false
            switch result {
            case .success(let value): onSuccess(value)
            case .failure(let error): onError(error)
            }
            // A callback can start another selection; do not clear its picker.
            if self.latestRequest == nil { onFinish() }
        }
    }
}
