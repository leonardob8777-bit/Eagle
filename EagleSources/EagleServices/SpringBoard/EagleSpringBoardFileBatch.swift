import Foundation

/// Applies fixed-size SpringBoard recipes only after every target has a
/// complete snapshot. A failed write is rolled back and independently read.
nonisolated enum EagleSpringBoardFileBatch {
    struct Change {
        let path: String
        let desired: Data
    }

    enum Outcome: Equatable {
        case applied
        case alreadyDesired
        case rejected(String)
        case recovered(String)
        case recoveryUnverified(String)
    }

    static func run(
        changes: [Change],
        maximumSize: Int,
        read: (String, Int) -> Data?,
        write: (String, Data) -> Bool
    ) -> Outcome {
        guard !changes.isEmpty, maximumSize > 0 else { return .rejected("empty recipe") }
        var seen = Set<String>()
        var originals: [String: Data] = [:]
        for change in changes {
            guard !change.path.isEmpty, seen.insert(change.path).inserted,
                  !change.desired.isEmpty, change.desired.count <= maximumSize,
                  let previous = read(change.path, maximumSize),
                  !previous.isEmpty, previous.count == change.desired.count else {
                return .rejected(change.path)
            }
            originals[change.path] = previous
        }

        var attempted: [String] = []
        for change in changes {
            guard let previous = originals[change.path] else { return .rejected(change.path) }
            if previous == change.desired { continue }
            attempted.append(change.path)
            let accepted = write(change.path, change.desired)
            if accepted && read(change.path, maximumSize) == change.desired { continue }

            var recovered = true
            for path in attempted.reversed() {
                guard let original = originals[path] else { recovered = false; continue }
                let rollbackAccepted = write(path, original)
                if !rollbackAccepted || read(path, maximumSize) != original {
                    recovered = false
                }
            }
            return recovered ? .recovered(change.path) : .recoveryUnverified(change.path)
        }
        return attempted.isEmpty ? .alreadyDesired : .applied
    }
}
