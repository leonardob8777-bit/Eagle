// File preview selection extracted from FileView.swift and FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation
import UIKit
import UniformTypeIdentifiers

nonisolated enum EagleFilePreview {
    case loading
    case text(String, Bool)
    case image(UIImage)
    case media(URL)
    case error(String)
}

nonisolated struct EagleLoadedFile {
    let preview: EagleFilePreview
    let text: String
    let editable: Bool
}

nonisolated enum EagleFilePreviewLoader {
    static func load(
        item: EagleFileItem,
        readsSandbox: Bool,
        readData: (String, Int) -> Data?,
        prepareMedia: (EagleFileItem, Int64) -> URL?,
        unreadableDetails: (String) -> String
    ) -> EagleLoadedFile {
        if isImage(item) {
            if let data = readData(item.path, 8 * 1024 * 1024),
               let img = UIImage(data: data) {
                return EagleLoadedFile(preview: .image(img), text: "", editable: false)
            }
        }

        if isMedia(item), let url = prepareMedia(item, 128 * 1024 * 1024) {
            return EagleLoadedFile(preview: .media(url), text: "", editable: false)
        }

        guard let data = readData(item.path, 2 * 1024 * 1024) else {
            let err = readsSandbox ? "Failed to read file.\n\n" + unreadableDetails(item.path) : "Failed to read file."
            return EagleLoadedFile(preview: .error(err), text: err, editable: false)
        }

        let rendered = EagleFileContent.render(data: data)
        return EagleLoadedFile(preview: .text(rendered.text, rendered.editable), text: rendered.text, editable: rendered.editable)
    }

    static func isImage(_ item: EagleFileItem) -> Bool {
        if let type = item.type, type.isSubtype(of: .image) { return true }
        let ext = (item.path as NSString).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "heic", "heif", "bmp", "tif", "tiff", "webp"].contains(ext)
    }

    static func isMedia(_ item: EagleFileItem) -> Bool {
        if let type = item.type, type.isSubtype(of: .audio) || type.isSubtype(of: .movie) || type.isSubtype(of: .video) {
            return true
        }
        let ext = (item.path as NSString).pathExtension.lowercased()
        if ["mp4", "mov", "m4v", "avi", "mkv"].contains(ext) { return true }
        if ["mp3", "m4a", "m4b", "aac", "aiff", "wav", "caf", "flac", "opus", "ogg", "wma", "amr", "3gp"].contains(ext) { return true }
        return false
    }
}
