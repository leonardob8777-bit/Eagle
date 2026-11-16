// File export extracted from FileInfoSheet.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct EagleFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let url: URL

    init(url: URL) {
        self.url = url
    }

    init(configuration: ReadConfiguration) throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        let data = configuration.file.regularFileContents ?? Data()
        try data.write(to: tmp)
        self.url = tmp
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        return try FileWrapper(url: url, options: .immediate)
    }
}
