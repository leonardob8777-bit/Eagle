import CoreTransferable
import Foundation
import UniformTypeIdentifiers

struct EagleWallpaperMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let fm = FileManager.default
            let folder = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Wallpaper Drafts", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
            try fm.copyItem(at: received.file, to: destination)
            return EagleWallpaperMovie(url: destination)
        }
    }
}
