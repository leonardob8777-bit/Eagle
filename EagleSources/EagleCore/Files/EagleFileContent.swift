// File presentation extracted from FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

nonisolated enum EagleFileContent {
    static func render(data: Data) -> (text: String, editable: Bool) {
        if data.isEmpty {
            return ("(empty file)", true)
        }
        if let plist = propertyListText(data: data) {
            return (plist, false)
        }
        if let text = decodedText(data: data) {
            return (text, true)
        }
        return (hexDump(data: data), false)
    }

    private static func propertyListText(data: Data) -> String? {
        guard data.starts(with: Data("bplist".utf8)) || data.starts(with: Data("<?xml".utf8)) else {
            return nil
        }
        guard let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
            return nil
        }
        if JSONSerialization.isValidJSONObject(obj),
           let jsondata = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
           let json = String(data: jsondata, encoding: .utf8) {
            return json
        }
        if let xmldata = try? PropertyListSerialization.data(fromPropertyList: obj, format: .xml, options: 0),
           let xml = String(data: xmldata, encoding: .utf8) {
            return xml
        }
        return String(describing: obj)
    }

    private static func decodedText(data: Data) -> String? {
        let encs: [String.Encoding] = [
            .utf8, .utf16, .utf16LittleEndian, .utf16BigEndian, .utf32, .utf32LittleEndian,
            .utf32BigEndian, .ascii, .isoLatin1, .windowsCP1252, .macOSRoman, .nonLossyASCII
        ]
        for enc in encs {
            guard let value = String(data: data, encoding: enc) else { continue }
            if looksLikeText(value) {
                return value
            }
        }
        return nil
    }

    private static func looksLikeText(_ value: String) -> Bool {
        if value.isEmpty { return true }
        let scalars = value.unicodeScalars
        let bad = scalars.filter { scalar in
            let v = scalar.value
            if v == 9 || v == 10 || v == 13 { return false }
            if v < 32 { return true }
            if v >= 0x7F && v <= 0x9F { return true }
            return false
        }
        return Double(bad.count) / Double(scalars.count) < 0.01
    }

    private static func hexDump(data: Data) -> String {
        let limit = min(data.count, 4096)
        let chunk = data.prefix(limit)
        var lines: [String] = []
        lines.append("Binary data (\(data.count) bytes). Showing first \(limit) bytes:")
        lines.append("")

        var off = 0
        while off < chunk.count {
            let row = chunk[off..<min(off + 16, chunk.count)]
            let hex = row.map { String(format: "%02X", $0) }.joined(separator: " ")
            let ascii = row.map { byte -> String in
                if byte >= 32 && byte <= 126 {
                    return String(UnicodeScalar(byte))
                }
                return "."
            }.joined()
            lines.append(String(format: "%08X  %-47@  %@", off, hex as NSString, ascii))
            off += 16
        }

        return lines.joined(separator: "\n")
    }
}
