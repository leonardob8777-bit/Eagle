import Foundation
import MachO

/// Identifies the currently loaded Eagle executable without opening a file or
/// entering Prepare. An LC_UUID identifies linked code, not a signed IPA or
/// its resources; a failed parse is diagnostic-only and must not block sharing.
nonisolated enum EagleExecutableIdentity {
    private static let maximumHeaderBytes = 256 * 1024
    private static let maximumCommands = 16_384

    static let currentUUID: String = readCurrentUUID()

    private static func readCurrentUUID() -> String {
        guard let image = _dyld_get_image_header(0),
              image.pointee.magic == MH_MAGIC_64,
              image.pointee.filetype == MH_EXECUTE else { return "unknown" }

        let header = UnsafeRawPointer(image).load(as: mach_header_64.self)
        let headerSize = MemoryLayout<mach_header_64>.size
        let commandSize = Int(header.sizeofcmds)
        guard commandSize >= MemoryLayout<uuid_command>.size,
              commandSize <= maximumHeaderBytes - headerSize else { return "unknown" }
        let bytes = Data(bytes: UnsafeRawPointer(image), count: headerSize + commandSize)
        return uuidString(fromMachOHeader: bytes) ?? "unknown"
    }

    /// Internal parser permits malformed-header fixtures without touching the
    /// loaded process image. It reads at most the bounded load-command table.
    static func uuidString(fromMachOHeader data: Data) -> String? {
        let headerSize = MemoryLayout<mach_header_64>.size
        let loadCommandSize = MemoryLayout<load_command>.size
        let uuidCommandSize = MemoryLayout<uuid_command>.size
        guard data.count >= headerSize, data.count <= maximumHeaderBytes else { return nil }

        return data.withUnsafeBytes { bytes in
            let header = bytes.loadUnaligned(as: mach_header_64.self)
            guard header.magic == MH_MAGIC_64,
                  header.filetype == MH_EXECUTE,
                  header.ncmds > 0,
                  Int(header.ncmds) <= maximumCommands,
                  Int(header.sizeofcmds) >= loadCommandSize,
                  Int(header.sizeofcmds) <= data.count - headerSize,
                  Int(header.ncmds) <= Int(header.sizeofcmds) / loadCommandSize else {
                return nil
            }

            let end = headerSize + Int(header.sizeofcmds)
            var offset = headerSize
            var found: String?
            for _ in 0..<Int(header.ncmds) {
                guard offset <= end - loadCommandSize else { return nil }
                let command = bytes.loadUnaligned(fromByteOffset: offset, as: load_command.self)
                let size = Int(command.cmdsize)
                guard size >= loadCommandSize, size <= end - offset,
                      size.isMultiple(of: 8) else { return nil }
                if command.cmd == LC_UUID {
                    guard size >= uuidCommandSize, found == nil else { return nil }
                    let uuid = bytes.loadUnaligned(fromByteOffset: offset, as: uuid_command.self)
                    guard withUnsafeBytes(of: uuid.uuid, { $0.contains(where: { $0 != 0 }) }) else {
                        return nil
                    }
                    found = UUID(uuid: uuid.uuid).uuidString
                }
                offset += size
            }
            return offset == end ? found : nil
        }
    }
}
