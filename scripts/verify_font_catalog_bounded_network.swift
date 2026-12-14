import Foundation

@main struct FontCatalogBoundedNetworkChecks {
    static func main() async throws {
        let base = URL(string: "http://127.0.0.1:\(CommandLine.arguments[1])")!
        let transport = EagleFontRepositoryTransport.makeLive()
        let valid = try await transport.catalogData(base.appendingPathComponent("small"))
        precondition(valid == Data("{\"fonts\":[]}".utf8))

        for (path, code) in [
            ("missing", URLError.badServerResponse),
            ("empty", URLError.cannotDecodeContentData),
            ("announced", URLError.dataLengthExceedsMaximum),
            ("streamed", URLError.dataLengthExceedsMaximum),
        ] {
            do {
                _ = try await transport.catalogData(base.appendingPathComponent(path))
                preconditionFailure("Accepted \(path) catalog")
            } catch let error as URLError {
                precondition(error.code == code, "\(path): \(error)")
            }
        }

        let pending = Task {
            try await transport.catalogData(base.appendingPathComponent("cancelled"))
        }
        try await Task.sleep(nanoseconds: 30_000_000)
        pending.cancel()
        do {
            _ = try await pending.value
            preconditionFailure("A cancelled catalog completed")
        } catch let error as URLError {
            precondition(error.code == .cancelled, "Active cancellation: \(error)")
        }
        for _ in 0..<10 {
            let immediate = Task {
                try await transport.catalogData(base.appendingPathComponent("cancelled"))
            }
            immediate.cancel()
            do {
                _ = try await immediate.value
                preconditionFailure("An immediately cancelled catalog completed")
            } catch let error as URLError {
                precondition(error.code == .cancelled, "Immediate cancellation: \(error)")
            }
        }
        print("PASS: font catalog GET, HTTP/empty errors, announced/streamed limits and cancellation")
    }
}
