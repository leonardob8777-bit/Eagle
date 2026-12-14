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
        print("PASS: bounded download accepts GET and POST data and rejects announced and streamed excess")
    }
}
