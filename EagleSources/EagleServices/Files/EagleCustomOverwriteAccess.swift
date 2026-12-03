import Combine
import Foundation

nonisolated enum EagleCustomOverwriteOutcome: Equatable {
    case applied
    case alreadyDesired
    case unchanged
    case recovered
    case recoveryUnverified
    case rejected(String)
}

/// Observable boundary for a bounded, verified VFS overwrite.
@MainActor
final class EagleCustomOverwriteAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    private let ready: () -> Bool
    private let log: (String) -> Void
    private let overwrite: (_ target: String, _ source: String) -> Bool
    private let readComplete: (_ path: String, _ maximumSize: Int) -> Data?

    var isReady: Bool { ready() }

    init(
        objectWillChange: ObservableObjectPublisher,
        ready: @escaping () -> Bool,
        log: @escaping (String) -> Void,
        overwrite: @escaping (_ target: String, _ source: String) -> Bool,
        readComplete: @escaping (_ path: String, _ maximumSize: Int) -> Data?
    ) {
        self.objectWillChange = objectWillChange
        self.ready = ready
        self.log = log
        self.overwrite = overwrite
        self.readComplete = readComplete
    }

    func record(_ message: String) { log(message) }

    func writeVerified(
        target: String, source: String, maximumSize: Int = 8 * 1024 * 1024
    ) -> EagleCustomOverwriteOutcome {
        guard isReady else { return .rejected("VFS is not ready.") }
        guard EagleCustomOverwriteFiles.validatedTargetPath(target) == target,
              (try? FileManager.default.destinationOfSymbolicLink(atPath: target)) == nil else {
            return .rejected("Target path is invalid or is a symbolic link.")
        }
        guard maximumSize > 0,
              let previous = readComplete(target, maximumSize),
              !previous.isEmpty, previous.count <= maximumSize else {
            return .rejected("Target could not be read completely within the 8 MB limit.")
        }
        guard let sourceBytes = EagleCustomOverwriteFiles.readCompleteSource(
            atPath: source, maximumSize: maximumSize
        ), !sourceBytes.isEmpty, sourceBytes.count <= previous.count else {
            return .rejected("Source must be a readable regular file no larger than the target or 8 MB.")
        }

        // The native operation zeroes the remainder of a larger target. Model
        // that exact result so readback checks every byte, including padding.
        var desired = sourceBytes
        if previous.count > sourceBytes.count {
            desired.append(Data(repeating: 0, count: previous.count - sourceBytes.count))
        }
        let outcome = EagleVerifiedFileTransaction.run(
            previous: previous, desired: desired,
            write: { bytes in
                let temporary = FileManager.default.temporaryDirectory
                    .appendingPathComponent("eagle-custom-overwrite-\(UUID().uuidString).bin")
                defer { try? FileManager.default.removeItem(at: temporary) }
                do {
                    try bytes.write(to: temporary, options: .atomic)
                    return overwrite(target, temporary.path)
                } catch {
                    return false
                }
            },
            read: { readComplete(target, maximumSize) }
        )
        switch outcome {
        case .applied: return .applied
        case .alreadyDesired: return .alreadyDesired
        case .unchanged: return .unchanged
        case .recovered: return .recovered
        case .recoveryUnverified: return .recoveryUnverified
        }
    }

    static func legacy(manager: EagleAccessManager) -> EagleCustomOverwriteAccess {
        EagleCustomOverwriteAccess(
            objectWillChange: manager.objectWillChange,
            ready: { manager.vfsready },
            log: { manager.logmsg($0) },
            overwrite: { target, source in
                manager.vfsoverwritefromlocalpath(target: target, source: source)
            },
            readComplete: { path, maximumSize in
                guard maximumSize > 0 else { return nil }
                let size = manager.vfssize(path: path)
                guard size > 0, size <= Int64(maximumSize),
                      let data = manager.vfsread(path: path, maxSize: maximumSize),
                      data.count == Int(size) else { return nil }
                return data
            }
        )
    }
}
