import Foundation

@MainActor
final class EagleFilePreviewResources {
    private var latestRequest: UUID?
    private var ownedFiles: Set<URL> = []

    func begin() -> UUID {
        let request = UUID()
        latestRequest = request
        return request
    }

    func accept(_ request: UUID, createdFiles: [URL]) -> Bool {
        let files = Set(createdFiles)
        guard latestRequest == request else {
            remove(files.subtracting(ownedFiles))
            return false
        }
        remove(ownedFiles.subtracting(files))
        ownedFiles = files
        return true
    }

    func retainCreatedFile(_ url: URL?) {
        if let url {
            ownedFiles.insert(url)
        }
    }

    func close() {
        latestRequest = nil
        remove(ownedFiles)
        ownedFiles.removeAll()
    }

    private func remove(_ files: Set<URL>) {
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
