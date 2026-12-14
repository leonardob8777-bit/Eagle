import Foundation

@main struct BoundedDownloadChecks {
    static func main() async throws {
        let base = URL(string: "http://127.0.0.1:\(CommandLine.arguments[1])")!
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
        print("PASS: bounded download accepts GET and POST, cancels excess, active and immediate tasks")
    }
}
