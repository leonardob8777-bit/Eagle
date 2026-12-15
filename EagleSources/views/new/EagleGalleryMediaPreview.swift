import SwiftUI

typealias EagleGalleryMediaPreview = EagleRemoteMediaPreview<EagleRainbowSpinner, EagleGalleryPresentationMotion>

extension EagleRemoteMediaPreview where LoadingIndicator == EagleRainbowSpinner, ImageMotion == EagleGalleryPresentationMotion {
    init(
        url: URL?,
        animated: Bool = false,
        contentMode: ContentMode = .fill,
        showsRetry: Bool = true,
        compactPlaceholder: Bool = false,
        thumbnail: Bool = false,
        background: Color = Color(uiColor: .tertiarySystemFill),
        presentationMotion: Bool = false,
        onReady: ((Bool) -> Void)? = nil
    ) {
        self.init(
            url: url,
            animated: animated,
            contentMode: contentMode,
            showsRetry: showsRetry,
            compactPlaceholder: compactPlaceholder,
            thumbnail: thumbnail,
            background: background,
            presentationMotion: presentationMotion,
            onReady: onReady,
            loadingIndicator: { EagleRainbowSpinner(size: 22) },
            imageMotion: { EagleGalleryPresentationMotion(active: $0) },
            localizedText: { en, es in EagleLocalization.text(en: en, es: es) }
        )
    }
}
