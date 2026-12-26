// Isolated simulator harness: never loads Eagle's access/runtime engines.
import SwiftUI
import UIKit

enum EagleLocalization {
    static func text(en: String, es: String) -> String { es }
}

@main
struct NotificationPreviewApp: App {
    var body: some Scene {
        WindowGroup {
            if let argument = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--phase=") }),
               let phase = Double(argument.dropFirst(8)) {
                FrozenMorphScreen(phase: phase)
            } else {
                PreviewScreen()
                    .background(EagleNotificationInstaller().frame(width: 0, height: 0))
                    .preferredColorScheme(ProcessInfo.processInfo.arguments.contains("--light") ? .light : .dark)
            }
        }
    }
}

struct PreviewScreen: View {
    @State private var taps = 0
    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Image(systemName: "sparkles").font(.system(size: 46))
                Text("EAGLE").font(.largeTitle.weight(.bold))
                Text("Notificaciones dinámicas").foregroundStyle(.secondary)
                Button("Island aplicada") {
                    EagleNotifications.shared.result(true, title: "Island Gallery", message: "Tema aplicado correctamente")
                }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                Button("Mostrar error") {
                    EagleNotifications.shared.result(false, title: "No se pudo aplicar", message: "El tema anterior se conservó. Toca para leer los detalles completos del resultado sin perder el estado de la pantalla.")
                }
                Button("Control de fondo: \(taps)") { taps += 1 }
                Spacer()
            }
            .padding(.top, 120)
            .frame(maxWidth: .infinity)
            .navigationTitle("Eagle")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task { await verifyNotifications() }
    }

    @MainActor
    private func verifyNotifications() async {
        verifyGeometry()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let center = EagleNotifications.shared
        for _ in 0..<100 {
            if UIApplication.shared.applicationState == .active { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if ProcessInfo.processInfo.arguments.contains("--demo") {
            center.result(true, title: "Island Gallery", message: "Tema aplicado correctamente")
            try? await Task.sleep(nanoseconds: 400_000_000)
            center.hold()
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--demo-error") {
            center.result(false, title: "Dock Gallery", message: "El tema no se aplicó. Se conservó el anterior.")
            try? await Task.sleep(nanoseconds: 400_000_000)
            center.hold()
            return
        }
        center.show(title: "First", message: "First")
        try? await Task.sleep(nanoseconds: 400_000_000)
        let first = center.current?.id
        assert(first != nil, "preview is not active")
        center.result(false, title: "Second", message: "Failed")
        assert(center.current?.id != first && center.visible, "replacement must appear immediately")
        for index in 0..<12 {
            center.result(index.isMultiple(of: 2), title: "Repeat \(index)", message: "Updated")
            assert(center.current?.title == "Repeat \(index)" && center.visible,
                   "repeated result waited for the previous animation")
        }
        center.result(false, title: "Second", message: "Failed")
        print("Instant replacement: \(center.current?.title ?? "nil"), visible: \(center.visible)")
        fflush(stdout)
        assert(center.current?.kind == .error)
        center.dismiss()
        center.result(true, title: "Third", message: "Applied")
        try? await Task.sleep(nanoseconds: 500_000_000)
        assert(center.current?.title == "Third", "stale dismiss removed replacement")
        center.dismiss()
        try? await Task.sleep(nanoseconds: 350_000_000)
        center.result(true, title: "Third", message: "Late")
        try? await Task.sleep(nanoseconds: 700_000_000)
        assert(center.current?.message == "Late" && center.visible, "a result during another one's exit was lost")
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let overlay = scene.windows.first(where: { String(describing: type(of: $0)).contains("EagleNoticeWindow") }) else {
            fatalError("notification window missing")
        }
        let light = ProcessInfo.processInfo.arguments.contains("--light")
        assert(center.current?.lightCard == !light, "the card has the colour of the screen under it")
        assert(!overlay.isKeyWindow, "notification stole key-window focus")
        assert(overlay.hitTest(CGPoint(x: 5, y: overlay.bounds.height - 100), with: nil) == nil,
               "notification blocks controls outside card")
        assert(overlay.hitTest(CGPoint(x: overlay.bounds.midX, y: overlay.safeAreaInsets.top + 44), with: nil) != nil,
               "notification card cannot be tapped")
        center.hold()
        try? await Task.sleep(nanoseconds: 4_500_000_000)
        assert(center.current?.title == "Third", "reading details did not cancel expiry")
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        try? await Task.sleep(nanoseconds: 100_000_000)
        assert(center.current == nil && !center.visible, "background notification retained")
        assert(!scene.windows.contains(where: { String(describing: type(of: $0)).contains("EagleNoticeWindow") && !$0.isHidden }),
               "background overlay remained visible")
        await verifySheets(in: scene, light: light)
        center.result(true, title: "Expires", message: "Auto dismiss")
        try? await Task.sleep(nanoseconds: 7_500_000_000)
        print("Expiry: \(center.current?.title ?? "nil"), visible: \(center.visible)")
        fflush(stdout)
        assert(center.current == nil, "notification failed to expire")
        print("PASS: notification replacement, cancellation, hold, expiry, background teardown and touch passthrough")
        fflush(stdout)
        center.result(true, title: "Island Gallery", message: "Tema aplicado correctamente")
        try? await Task.sleep(nanoseconds: 400_000_000)
        center.hold()
    }

    /// The card goes by the sheet in front, if it reaches the top, and not by the app under it.
    @MainActor
    private func verifySheets(in scene: UIWindowScene, light: Bool) async {
        guard let window = scene.windows.first(where: \.isKeyWindow), let root = window.rootViewController else {
            fatalError("app window missing")
        }
        assert(EagleStatusBar.topIsDark(in: window) == !light)
        for low in [false, true] {
            let sheet = UIViewController()
            sheet.overrideUserInterfaceStyle = light ? .dark : .light
            if low { sheet.sheetPresentationController?.detents = [.medium()] }
            root.present(sheet, animated: false)
            try? await Task.sleep(nanoseconds: 300_000_000)
            assert(EagleStatusBar.topIsDark(in: window) == (low ? !light : light), "the card ignores the sheet in front")
            sheet.dismiss(animated: false)
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        assert(EagleStatusBar.topIsDark(in: window) == !light)
    }

    private func verifyGeometry() {
        for width: CGFloat in [292, 347, 365, 374, 396] {
            for height: CGFloat in [70, 88, 132, 240] {
                let rect = CGRect(x: 14, y: 6, width: width, height: height)
                assert(EagleNoticeRift(run: 0, open: 0).path(in: rect).isEmpty, "something shows before the crack runs")
                for step in 0...100 {
                    let part = CGFloat(step) / 100
                    let crack = EagleNoticeRift(run: part, open: 0).path(in: rect).boundingRect
                    if !crack.isNull {
                        assert(crack.height < 20, "the crack is already a card")
                        assert(abs(crack.midX - rect.midX) < 0.01, "the crack does not start in the middle")
                    }
                    let opening = EagleNoticeRift(run: 1, open: part * 1.05).path(in: rect).boundingRect
                    assert(opening.minX.isFinite && opening.minY.isFinite && opening.maxY.isFinite)
                    assert(opening.width <= width + 0.01, "wider than the card")
                    assert(opening.minY >= rect.minY - 10 && opening.maxY <= rect.maxY + 10, "it opens too far")
                }
                let card = EagleNoticeRift(run: 1, open: 1).path(in: rect)
                let bounds = card.boundingRect
                assert(abs(bounds.minY - rect.minY) < 0.01 && abs(bounds.maxY - rect.maxY) < 0.01)
                assert(abs(bounds.width - width) < 0.01)
                let round = Path(roundedRect: rect, cornerRadius: EagleNoticeRift.corner, style: .circular)
                // Not on the edge's own line, where a point is neither in nor out.
                for x in stride(from: rect.minX + 0.5, to: rect.maxX, by: 1) {
                    for y in stride(from: rect.minY + 0.5, to: rect.maxY, by: 1) {
                        let inner = CGPoint(x: x, y: y)
                        let near = round.strokedPath(StrokeStyle(lineWidth: 0.6)).contains(inner)
                        assert(near || card.contains(inner) == round.contains(inner), "the open card is not rounded")
                    }
                }
            }
        }
        print("PASS: the crack starts empty, stays thin until it opens and ends as the rounded card")
        fflush(stdout)
    }
}

/// `--phase=` 0 to 0.4, the crack runs; to 1, it opens.
struct FrozenMorphScreen: View {
    let phase: CGFloat
    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            EagleNoticeRift(run: min(phase / 0.4, 1), open: max(0, (phase - 0.4) / 0.6))
                .fill(.white)
                .frame(height: 70)
                .padding(.horizontal, 14)
                .padding(.top, 6)
        }
    }
}
