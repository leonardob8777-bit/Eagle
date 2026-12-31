import Foundation
import MachO
import ObjectiveC.runtime

/// Locates this code's image through ordinary Objective-C class metadata rather
/// than a function address, which also works when a host loads it as a dylib.
nonisolated private final class EagleExecutableImageMarker: NSObject {}

/// Identifies the currently loaded Eagle module without opening a file or
/// entering Prepare. An LC_UUID identifies linked code, not a signed IPA or
/// its resources; a failed parse is diagnostic-only and must not block sharing.
nonisolated enum EagleExecutableIdentity {
    private static let maximumHeaderBytes = 256 * 1024
    private static let maximumCommands = 16_384
    private static let maximumImages = 4096

    /// Existing journal callers retain this property name. New records identify
    /// the Eagle code module; older records may instead identify their host and
    /// are deliberately not relabeled or rewritten.
    static let currentUUID: String = readCurrentUUID()
    static let hostUUID: String = readHostUUID()

    private static func readCurrentUUID() -> String {
        guard let ownerName = class_getImageName(EagleExecutableImageMarker.self) else { return "unknown" }
        let imageCount = _dyld_image_count()
        guard imageCount > 0, imageCount <= maximumImages else { return "unknown" }
        let owner = String(cString: ownerName)
        var selected: UnsafePointer<mach_header>?
        for index in 0..<imageCount {
            guard let name = _dyld_get_image_name(index), String(cString: name) == owner else { continue }
            // Ambiguous metadata is not a reason to substitute the host image.
            guard selected == nil, let image = _dyld_get_image_header(index) else { return "unknown" }
            selected = image
        }
        return readUUID(from: selected)
    }

    private static func readHostUUID() -> String {
        guard let image = _dyld_get_image_header(0), image.pointee.filetype == MH_EXECUTE else { return "unknown" }
        return readUUID(from: image)
    }

    private static func readUUID(from image: UnsafePointer<mach_header>?) -> String {
        guard let image,
              image.pointee.magic == MH_MAGIC_64,
              image.pointee.filetype == MH_EXECUTE || image.pointee.filetype == MH_DYLIB else { return "unknown" }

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
                  header.filetype == MH_EXECUTE || header.filetype == MH_DYLIB,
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
