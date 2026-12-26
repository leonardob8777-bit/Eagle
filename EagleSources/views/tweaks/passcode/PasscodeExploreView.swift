//
//  PasscodeExploreView.swift
//  Eagle
//
//  Created by neonmodder123 on 20/05/2026.
//

import SwiftUI
import WebKit

enum EaglePasscodeFavorites {
    static let storageKey = "eagle.passcode.favoriteThemeIDs"

    static func decode(_ value: String) -> Set<String> {
        guard let data = value.data(using: .utf8),
              let identifiers = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return Set(identifiers)
    }

    static func encode(_ identifiers: Set<String>) -> String {
        guard let data = try? JSONEncoder().encode(identifiers.sorted()),
              let value = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return value
    }
}

/// A complete iPhone at the screen's own proportions (1170 × 2532): the screen content fills the
/// display, inside a thin black bezel whose corners follow the width. Used wherever Eagle shows a
/// wallpaper or passcode capture, so they are never cropped and nothing is laid over them.
struct EagleDeviceFrame<Screen: View>: View {
    @ViewBuilder let screen: () -> Screen

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let bezel = max(2, width * 0.022)
            let outer = width * 0.15
            screen()
                .frame(width: width - bezel * 2, height: proxy.size.height - bezel * 2)
                .clipShape(RoundedRectangle(cornerRadius: outer - bezel, style: .continuous))
                .padding(bezel)
                .background(Color.black, in: RoundedRectangle(cornerRadius: outer, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: outer, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                }
        }
        .aspectRatio(1170.0 / 2532.0, contentMode: .fit)
    }
}

/// The styles side by side, each on its iPhone.
struct EaglePasscodeCarousel: View {
    let styles: [PasscodeGalleryTheme]
    let chosen: PasscodeGalleryTheme
    @ObservedObject var gallery: EaglePasscodeGalleryStore
    let choose: (PasscodeGalleryTheme) -> Void

    /// The animation of the one that has stayed in the middle, where it has one.
    @State private var animation: (id: String, html: String)?
    /// The one that was tapped to see it move, where it does not do it by itself.
    @State private var askedID: String?
    /// Those whose picture could not be downloaded, which is when "Try again" shows on them.
    @State private var failed: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var moves: Bool {
        askedID == chosen.id || !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    var body: some View {
        EaglePhoneCarousel(items: styles, chosen: chosen, choose: choose, open: { askedID = $0.id }) { style in
            EaglePasscodePhone {
                EagleGalleryArt(url: gallery.previewURL(for: style), pixels: 1200, showsRetry: true, onFailed: {
                    if $0 { failed.insert(style.id) } else { failed.remove(style.id) }
                }) {
                    ZStack {
                        Color(uiColor: .secondarySystemGroupedBackground)
                        if !failed.contains(style.id) { EagleRainbowSpinner(size: 18) }
                    }
                }
                .id(gallery.previewURL(for: style))
                if let animation, animation.id == style.id {
                    EaglePasscodeHTMLPreview(html: animation.html)
                }
            }
        }
        .task(id: "\(chosen.id)-\(moves)") {
            guard moves else { return animation = nil }
            guard chosen.hasAnimatedPreview, animation?.id != chosen.id else { return }
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled, let html = try? await gallery.animatedPreviewHTML(for: chosen),
                  !Task.isCancelled else { return }
            animation = (chosen.id, html)
        }
        .accessibilityElement(children: failed.contains(chosen.id) ? .contain : .ignore)
        .accessibilityLabel(chosen.displayName)
        .accessibilityAdjustableAction { direction in
            let index = (styles.firstIndex { $0.id == chosen.id } ?? 0) + (direction == .increment ? 1 : -1)
            if styles.indices.contains(index) { choose(styles[index]) }
        }
        .accessibilityIdentifier("passcode-carousel")
    }
}

/// The lock screen asking for the passcode, on an iPhone. There is nothing around the numbers, so all of it is
/// a little larger: they are what there is to see.
struct EaglePasscodePhone<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        EagleDeviceFrame {
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack { content }
                    .frame(width: width, height: proxy.size.height)
                    .scaleEffect(1.12, anchor: UnitPoint(x: 0.5, y: 0.56))
                    .overlay(alignment: .top) {
                        // The Dynamic Island, so that it reads as a real iPhone.
                        Capsule(style: .continuous)
                            .fill(Color.black)
                            .frame(width: width * 0.31, height: width * 0.09)
                            .padding(.top, width * 0.035)
                            .accessibilityHidden(true)
                    }
            }
        }
        .contentShape(Rectangle())
    }
}

/// The person's own numbers, large, each ready to be replaced.
struct EaglePasscodeKeypad<Key: View>: View {
    /// From the first one to the last, three in each row. Nil leaves its place empty.
    let layout: [String?]
    @ViewBuilder let key: (String) -> Key

    var body: some View {
        GeometryReader { proxy in
            let phone = EaglePhoneStage.phone(in: proxy.size)
            EaglePasscodePhone {
                GeometryReader { screen in face(screen.size) }
                    .background(LinearGradient(
                        colors: [Color(white: 0.13), Color(white: 0.01)], startPoint: .top, endPoint: .bottom
                    ))
            }
            .frame(width: phone.width, height: phone.height)
            .shadow(color: .black.opacity(0.35), radius: 12, y: 7)
            .environment(\.colorScheme, .dark)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    /// Everything where it is in the styles' pictures, so going from one to the other moves nothing.
    private func face(_ screen: CGSize) -> some View {
        let width = screen.width, height = screen.height
        return ZStack {
            Text(EagleLocalization.text(en: "Enter Passcode", es: "Introduce el código"))
                .font(.system(size: width * 0.048))
                .position(x: width / 2, y: height * 0.203)
            HStack(spacing: width * 0.064) {
                ForEach(0..<6, id: \.self) { _ in
                    Circle()
                        .strokeBorder(.white.opacity(0.9), lineWidth: 1)
                        .frame(width: width * 0.028, height: width * 0.028)
                }
            }
            .position(x: width / 2, y: height * 0.244)
            .accessibilityHidden(true)
            ForEach(Array(layout.enumerated()), id: \.offset) { index, digit in
                if let digit {
                    key(digit)
                        .frame(width: width * 0.207, height: width * 0.207)
                        .position(
                            x: width * (0.25 + 0.25 * CGFloat(index % 3)),
                            y: height * (0.39 + 0.109 * CGFloat(index / 3))
                        )
                }
            }
            HStack {
                Text(EagleLocalization.text(en: "Emergency", es: "Emergencia"))
                Spacer()
                Text(EagleLocalization.text(en: "Cancel", es: "Cancelar"))
            }
            .font(.system(size: width * 0.042))
            .padding(.horizontal, width * 0.14)
            .position(x: width / 2, y: height * 0.908)
            .accessibilityHidden(true)
        }
        .foregroundStyle(.white)
        .lineLimit(1)
    }
}

/// A style's animation, over its still picture. It is not seen until it has something to show.
private struct EaglePasscodeHTMLPreview: UIViewRepresentable {
    let html: String

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.allowsLinkPreview = false
        web.isUserInteractionEnabled = false
        web.alpha = 0
        web.navigationDelegate = context.coordinator
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        guard context.coordinator.loadedHTML != html else { return }
        context.coordinator.loadedHTML = html
        web.loadHTMLString(html, baseURL: nil)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedHTML: String?

        func webView(_ web: WKWebView, didFinish navigation: WKNavigation?) {
            // It has loaded, but its first frame is still on its way to the screen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak web] in web?.alpha = 1 }
        }
    }
}
