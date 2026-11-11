import Foundation

/// Executes only the paths selected after VarClean's existing confirmation.
nonisolated enum EagleVarCleanDeletion {
    struct Result {
        let deletedCount: Int
        let failures: [String]
    }

    static func delete(
        selectedPaths: [String],
        exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        remove: (String) throws -> Void = { try FileManager.default.removeItem(atPath: $0) }
    ) -> Result {
        let paths = selectedPaths.sorted { $0.count > $1.count }
        var deletedCount = 0
        var failures: [String] = []

        for path in paths {
            do {
                if exists(path) {
                    try remove(path)
                }
                deletedCount += 1
            } catch {
                failures.append("\(path): \(error.localizedDescription)")
            }
        }
        return Result(deletedCount: deletedCount, failures: failures)
    }
}
