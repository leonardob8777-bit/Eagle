import Darwin
import Foundation

nonisolated enum EagleLaunchdConfigurationState: Equatable {
    case checking
    case configuredEnabled
    case configuredDisabled
    case partial(disabled: Int, total: Int)
    case unavailable(lastKnownDisabled: Bool?)

    var isChecking: Bool {
        self == .checking
    }

    var isConfiguredEnabled: Bool {
        self == .configuredEnabled
    }

    var isConfiguredDisabled: Bool {
        self == .configuredDisabled
    }
}

nonisolated enum EagleFileExistenceState: Equatable {
    case checking
    case found
    case notFound
    case unavailable
}

nonisolated enum EagleLaunchdConfigurationReader {
    private static let disabledPlistPath =
        "/private/var/db/com.apple.xpc.launchd/disabled.plist"
    static let maximumConfigurationBytes = 16 * 1024 * 1024

    static func read(labels: [String]) -> EagleLaunchdConfigurationState? {
        read(labels: labels, atPath: disabledPlistPath)
    }

    static func read(labels: [String], atPath path: String) -> EagleLaunchdConfigurationState? {
        guard !labels.isEmpty,
              let data = readCompleteRegularFile(atPath: path),
              let plist = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
              ) as? [String: Any] else {
            return nil
        }

        let disabledCount = labels.reduce(into: 0) { count, label in
            if (plist[label] as? Bool) == true {
                count += 1
            }
        }

        switch disabledCount {
        case 0:
            return .configuredEnabled
        case labels.count:
            return .configuredDisabled
        default:
            return .partial(disabled: disabledCount, total: labels.count)
        }
    }

    private static func readCompleteRegularFile(atPath path: String) -> Data? {
        guard !path.isEmpty else { return nil }
        let descriptor = path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard Darwin.fstat(descriptor, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_size > 0, info.st_size <= maximumConfigurationBytes else { return nil }
        let expected = Int(info.st_size)
        var data = Data()
        data.reserveCapacity(expected)
        do {
            while data.count < expected {
                let chunk = try handle.read(upToCount: min(64 * 1024, expected - data.count))
                guard let chunk, !chunk.isEmpty else { return nil }
                data.append(chunk)
            }
            let extra = try handle.read(upToCount: 1)
            guard extra == nil || extra?.isEmpty == true else { return nil }
        } catch {
            return nil
        }
        return data
    }

    static func fileExistence(atPath path: String) -> EagleFileExistenceState {
        var fileStatus = stat()
        errno = 0
        let result = path.withCString { pointer in
            lstat(pointer, &fileStatus)
        }
        if result == 0 {
            return fileStatus.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG)
                ? .found : .unavailable
        }
        return errno == ENOENT ? .notFound : .unavailable
    }
}
