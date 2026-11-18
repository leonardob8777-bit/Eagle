import Foundation
import SwiftUI
import UIKit

struct EagleComposerPhonePreview: View {
    let wallpaper: UIImage
    let centeredWallpaper: UIImage
    let passcodeImages: [String: Data]
    let showsPasscode: Bool

    @GestureState private var revealsCenteredCrop = false

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 50, style: .continuous)
                    .fill(.black)
                    .frame(width: 286, height: 586)
                    .shadow(color: .black.opacity(0.24), radius: 24, y: 12)

                ZStack {
                    Image(uiImage: revealsCenteredCrop ? centeredWallpaper : wallpaper)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 268, height: 566)
                        .clipped()

                    if !showsPasscode {
                        lockScreenOverlay
                    } else {
                        passcodeOverlay
                    }
                }
                .frame(width: 268, height: 566)
                .clipShape(RoundedRectangle(cornerRadius: 42, style: .continuous))

                Capsule()
                    .fill(.black)
                    .frame(width: 86, height: 25)
                    .frame(height: 550, alignment: .top)
            }
            .frame(height: 600)

            Label(
                revealsCenteredCrop
                    ? EagleLocalization.text(en: "Centered crop", es: "Recorte centrado")
                    : EagleLocalization.text(en: "Hold to compare without Smart Focus", es: "Mantén pulsado para comparar sin Smart Focus"),
                systemImage: revealsCenteredCrop ? "circle.grid.cross" : "hand.tap.fill"
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(revealsCenteredCrop ? .orange : .secondary)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
            .gesture(
                LongPressGesture(minimumDuration: 0.05)
                    .updating($revealsCenteredCrop) { value, state, _ in
                        state = value
                    }
            )
        }
    }

    private var lockScreenOverlay: some View {
        VStack(spacing: 0) {
            Text(EagleLocalization.text(en: "Thursday, August 13", es: "jueves, 13 de agosto"))
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .padding(.top, 48)
            Text("9:41")
                .font(.system(size: 66, weight: .thin, design: .rounded))
                .tracking(-3)
            Spacer()
            HStack {
                Image(systemName: "flashlight.off.fill")
                Spacer()
                Image(systemName: "camera.fill")
            }
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 32)
            .padding(.bottom, 25)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.42), radius: 5, y: 2)
    }

    private var passcodeOverlay: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.26))
            VStack(spacing: 11) {
                Text(EagleLocalization.text(en: "Enter Passcode", es: "Ingresa el código"))
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.top, 50)
                HStack(spacing: 10) {
                    ForEach(0..<6, id: \.self) { _ in
                        Circle().stroke(.white, lineWidth: 1.6).frame(width: 10, height: 10)
                    }
                }
                passcodeGrid
                    .padding(.horizontal, 31)
                Spacer(minLength: 12)
            }
        }
    }

    private var passcodeGrid: some View {
        let layout = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "", "0", ""]
        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
            spacing: 8
        ) {
            ForEach(Array(layout.enumerated()), id: \.offset) { _, digit in
                if digit.isEmpty {
                    Color.clear.frame(height: 62)
                } else if let data = passcodeImages[digit], let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 62)
                }
            }
        }
    }
}
