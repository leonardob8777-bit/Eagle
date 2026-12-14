import Foundation

@main struct BoundedDownloadChecks {
    static func main() async throws {
        let base = URL(string: "http://127.0.0.1:\(CommandLine.arguments[1])")!
        let temporary = FileManager.default.temporaryDirectory
        let filePrefix = "eagle-download-\(getpid())-"
        func temporaryDownloads() throws -> Set<String> {
            Set(try FileManager.default.contentsOfDirectory(atPath: temporary.path)
                .filter { $0.hasPrefix(filePrefix) })
        }
        let previousDownloads = try temporaryDownloads()
        let (small, response) = try await EagleBoundedDownloadedData.fetch(
            URLRequest(url: base.appendingPathComponent("small")), maximumBytes: 3
        )
        precondition(small == Data([1, 2, 3]))
        precondition((response as? HTTPURLResponse)?.statusCode == 200)

        var post = URLRequest(url: base.appendingPathComponent("post-small"))
        post.httpMethod = "POST"
        post.httpBody = Data("{\"liked\":true}".utf8)
        let (posted, postResponse) = try await EagleBoundedDownloadedData.fetch(
            post, maximumBytes: 2
        )
        precondition(posted == Data("{}".utf8))
        precondition((postResponse as? HTTPURLResponse)?.statusCode == 200)

        for path in ["announced", "streamed"] {
            do {
                _ = try await EagleBoundedDownloadedData.fetch(
                    URLRequest(url: base.appendingPathComponent(path)), maximumBytes: 64 * 1024
                )
                preconditionFailure("Accepted an oversized \(path) response")
            } catch let error as URLError {
                precondition(error.code == .dataLengthExceedsMaximum,
                             "Oversized \(path) response returned \(error)")
            }
        }
        let pending = Task {
            try await EagleBoundedDownloadedData.fetch(
                URLRequest(url: base.appendingPathComponent("cancelled")),
                maximumBytes: 3 * 1024 * 1024
            )
        }
        try await Task.sleep(nanoseconds: 30_000_000)
        pending.cancel()
        do {
            _ = try await pending.value
            preconditionFailure("A cancelled download completed")
        } catch let error as URLError {
            precondition(error.code == .cancelled)
        }
        for _ in 0..<20 {
            let immediate = Task {
                try await EagleBoundedDownloadedData.fetch(
                    URLRequest(url: base.appendingPathComponent("cancelled")),
                    maximumBytes: 3 * 1024 * 1024
                )
            }
            immediate.cancel()
            do {
                _ = try await immediate.value
                preconditionFailure("An immediately cancelled download completed")
            } catch let error as URLError {
                precondition(error.code == .cancelled)
            }
        }

        let (file, fileResponse) = try await EagleBoundedDownloadedData.fetchFile(
            URLRequest(url: base.appendingPathComponent("file-small")), maximumBytes: 3
        )
        precondition((fileResponse as? HTTPURLResponse)?.statusCode == 200)
        let fileData = try Data(contentsOf: file)
        precondition(fileData == Data([1, 2, 3]))
        try FileManager.default.removeItem(at: file)
        precondition(!FileManager.default.fileExists(atPath: file.path))

        var filePost = URLRequest(url: base.appendingPathComponent("file-post-small"))
        filePost.httpMethod = "POST"
        filePost.httpBody = Data("{\"liked\":true}".utf8)
        let (postedFile, postedFileResponse) = try await EagleBoundedDownloadedData.fetchFile(
            filePost, maximumBytes: 2
        )
        precondition((postedFileResponse as? HTTPURLResponse)?.statusCode == 200)
        let postedFileData = try Data(contentsOf: postedFile)
        precondition(postedFileData == Data("{}".utf8))
        try FileManager.default.removeItem(at: postedFile)

        for path in ["file-announced", "file-streamed"] {
            do {
                _ = try await EagleBoundedDownloadedData.fetchFile(
                    URLRequest(url: base.appendingPathComponent(path)), maximumBytes: 64 * 1024
                )
                preconditionFailure("Accepted an oversized \(path) file")
            } catch let error as URLError {
                precondition(error.code == .dataLengthExceedsMaximum)
            }
        }
        let pendingFile = Task {
            try await EagleBoundedDownloadedData.fetchFile(
                URLRequest(url: base.appendingPathComponent("file-cancelled")),
                maximumBytes: 3 * 1024 * 1024
            )
        }
        try await Task.sleep(nanoseconds: 30_000_000)
        pendingFile.cancel()
        do {
            let (unexpected, _) = try await pendingFile.value
            try? FileManager.default.removeItem(at: unexpected)
            preconditionFailure("A cancelled file download completed")
        } catch let error as URLError {
            precondition(error.code == .cancelled)
        }
        for _ in 0..<20 {
            let immediate = Task {
                try await EagleBoundedDownloadedData.fetchFile(
                    URLRequest(url: base.appendingPathComponent("file-cancelled")),
                    maximumBytes: 3 * 1024 * 1024
                )
            }
            immediate.cancel()
            do {
                let (unexpected, _) = try await immediate.value
                try? FileManager.default.removeItem(at: unexpected)
                preconditionFailure("An immediately cancelled file download completed")
            } catch let error as URLError {
                precondition(error.code == .cancelled)
            }
        }
        let remainingDownloads = try temporaryDownloads()
        precondition(remainingDownloads == previousDownloads, "Owned download files leaked")
        print("PASS: bounded data/file GET and POST, early excess, active and immediate cancellation, file cleanup")
    }
}
