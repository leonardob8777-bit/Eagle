import SwiftUI
import UIKit

/// Opens the gallery once its themes and their order are here, and keeps in it what was being looked at.
struct DockGalleryOpening: ViewModifier {
    let hasThemes: Bool
    let canOpen: Bool
    @Binding var opened: Bool
    @Binding var session: EagleDockGallerySession
    let open: () -> Void
    /// What was being looked at when the gallery or Eagle was left: it is still there on coming back.
    @State private var left: EagleDockGallerySession?
    /// Behind another tab it still hears Eagle come and go, and what was left must wait for its return.
    @State private var onScreen = false
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .modifier(EagleGalleryOrder(kind: .dock, hasThemes: hasThemes))
            .onAppear {
                onScreen = true
                open()
                forget()
            }
            .task { await EagleGalleryServices.refreshDock() }
            .onChange(of: canOpen) { can in
                // Behind another tab the visit ends, but what was open stays as it was.
                if can { open() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                if onScreen { left = opened ? session : nil }
            }
            .onDisappear {
                onScreen = false
                left = opened ? session : nil
                left?.visitStarted = true
            }
            .onChange(of: session.shuffledRemoteIDs) { _ in
                // A new visit begins on coming back, and it would change the theme that was being looked at.
                guard let left, scenePhase == .active else { return }
                self.left = nil
                session = left
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                forget()
            }
    }

    /// Once it is back, any later change is no longer from having left.
    private func forget() {
        guard onScreen else { return }
        Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if onScreen { left = nil }
        }
    }
}
