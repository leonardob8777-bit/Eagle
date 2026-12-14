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
        unreadableDetails: (String) -> String,
        fileSize: (String) -> Int64?
    ) -> EagleLoadedFile {
        if isImage(item) {
            if let data = readData(item.path, 8 * 1024 * 1024),
               let img = EagleFileImagePreviewDecoder.decode(data) {
                return EagleLoadedFile(preview: .image(img), text: "", editable: false)
            }
        }

        if isMedia(item), let url = prepareMedia(item, 128 * 1024 * 1024) {
            return EagleLoadedFile(preview: .media(url), text: "", editable: false)
        }

        let textLimit = 2 * 1024 * 1024
        guard let data = readData(item.path, textLimit + 1) else {
            let err = readsSandbox ? "Failed to read file.\n\n" + unreadableDetails(item.path) : "Failed to read file."
            return EagleLoadedFile(preview: .error(err), text: err, editable: false)
        }

        let expectedSize = fileSize(item.path)
        let exceedsLimit = data.count > textLimit || (expectedSize.map { $0 > Int64(textLimit) } ?? false)
        let isComplete = !exceedsLimit && expectedSize == Int64(data.count)
        let rendered = EagleFileContent.render(data: Data(data.prefix(textLimit)))
        let editable = rendered.editable && isComplete
        let notice: String
        if exceedsLimit {
            notice = "\n\nPreview limited to 2 MiB. Editing is disabled."
        } else if !isComplete {
            notice = "\n\nFile could not be read completely. Editing is disabled."
        } else {
            notice = ""
        }
        // The empty-file placeholder is presentation, never editable content.
        let text = data.isEmpty ? "" : rendered.text
        return EagleLoadedFile(preview: .text(rendered.text + notice, editable), text: text, editable: editable)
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
