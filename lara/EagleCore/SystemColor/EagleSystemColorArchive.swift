import Foundation

// Extracted from the inherited SystemColor editor; parsing semantics are preserved.
nonisolated struct EagleSystemColorEntry: Sendable {
    let name: String
    let coloroff: Int

    let ogb: UInt8
    let ogg: UInt8
    let ogr: UInt8
    let oga: UInt8

    var b: UInt8
    var g: UInt8
    var r: UInt8
    var a: UInt8
}

nonisolated enum EagleSystemColorArchive {
    static func requireRange(_ data: Data, _ off: Int, _ count: Int) throws {
        guard off >= 0, count >= 0,
              count <= data.count,
              off <= data.count - count else {
            throw NSError(
                domain: "CAR",
                code: 99,
                userInfo: [NSLocalizedDescriptionKey: "file is truncated or has invalid offsets"]
            )
        }
    }

    static func tou32be(_ data: Data, _ off: Int) -> UInt32 {
        (UInt32(data[off]) << 24) |
        (UInt32(data[off + 1]) << 16) |
        (UInt32(data[off + 2]) << 8) |
        UInt32(data[off + 3])
    }

    static func tou16be(_ data: Data, _ off: Int) -> UInt16 {
        (UInt16(data[off]) << 8) |
        UInt16(data[off + 1])
    }

    static func parse(_ data: Data) throws -> [EagleSystemColorEntry] {
        try requireRange(data, 0, 0x1c)
        let magic = String(bytes: data[0..<8], encoding: .ascii)
        guard magic == "BOMStore" else {
            throw NSError(domain: "CAR", code: 1, userInfo: [NSLocalizedDescriptionKey: "invalid file"])
        }

        let idxoff = Int(tou32be(data, 0x10))
        let varoff = Int(tou32be(data, 0x18))

        try requireRange(data, varoff, 4)
        let varcount = Int(tou32be(data, varoff))
        var p = varoff + 4

        var blocks: [String: Int] = [:]

        for _ in 0..<varcount {
            try requireRange(data, p, 5)
            let id = Int(tou32be(data, p)); p += 4
            let len = Int(data[p]); p += 1

            try requireRange(data, p, len)
            let name = String(bytes: data[p..<p+len], encoding: .ascii) ?? ""
            p += len

            blocks[name] = id
        }

        guard let colorsblock = blocks["COLORS"] else {
            throw NSError(domain: "CAR", code: 2)
        }

        try requireRange(data, idxoff, 4)
        let nptr = Int(tou32be(data, idxoff))
        var ptrs: [(Int, Int)] = []

        for i in 0..<nptr {
            try requireRange(data, idxoff + 4 + i*8, 8)
            let off = Int(tou32be(data, idxoff + 4 + i*8))
            let len = Int(tou32be(data, idxoff + 4 + i*8 + 4))
            try requireRange(data, off, len)
            ptrs.append((off, len))
        }

        guard colorsblock >= 0, colorsblock < ptrs.count else {
            throw NSError(domain: "CAR", code: 5)
        }
        let root = ptrs[colorsblock]

        try requireRange(data, root.0, 12)
        let treemagic = String(bytes: data[root.0..<root.0+4], encoding: .ascii)
        guard treemagic == "tree" else { throw NSError(domain: "CAR", code: 3) }

        let childid = Int(tou32be(data, root.0 + 8))
        guard childid >= 0, childid < ptrs.count else {
            throw NSError(domain: "CAR", code: 6)
        }
        let child = ptrs[childid]

        try requireRange(data, child.0, 4)
        let isleaf = tou16be(data, child.0)
        let count = Int(tou16be(data, child.0 + 2))

        guard isleaf != 0 else { throw NSError(domain: "CAR", code: 4) }

        var result: [EagleSystemColorEntry] = []

        for i in 0..<count {
            let eOff = child.0 + 12 + i*8
            try requireRange(data, eOff, 8)

            let valblk = Int(tou32be(data, eOff))
            let keyblk = Int(tou32be(data, eOff + 4))

            guard valblk >= 0, valblk < ptrs.count,
                  keyblk >= 0, keyblk < ptrs.count else {
                throw NSError(domain: "CAR", code: 7)
            }
            let key = ptrs[keyblk]
            let val = ptrs[valblk]

            var s = key.0
            let end = key.0 + key.1

            while s < end && data[s] == 0 { s += 1 }

            var e = s
            while e < end && data[e] != 0 { e += 1 }

            let name = String(bytes: data[s..<e], encoding: .ascii) ?? "?"

            let cOff = val.0 + 8
            try requireRange(data, cOff, 4)

            let b = data[cOff]
            let g = data[cOff+1]
            let r = data[cOff+2]
            let a = data[cOff+3]

            result.append(EagleSystemColorEntry(
                name: name,
                coloroff: cOff,
                ogb: b, ogg: g, ogr: r, oga: a,
                b: b, g: g, r: r, a: a
            ))
        }

        return result.sorted { $0.name < $1.name }
    }
}
