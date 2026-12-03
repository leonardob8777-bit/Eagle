import Foundation

@main
struct VerifySpringBoardFileBatch {
    static func main() {
        let first = "/first.materialrecipe"
        let second = "/second.materialrecipe"
        let original = Data("AAAA".utf8)
        let desired = Data("BBBB".utf8)
        let changes = [
            EagleSpringBoardFileBatch.Change(path: first, desired: desired),
            .init(path: second, desired: desired)
        ]
        var files = [first: original, second: original]
        var writes = 0
        let read: (String, Int) -> Data? = { path, _ in files[path] }

        let applied = EagleSpringBoardFileBatch.run(
            changes: changes, maximumSize: 16, read: read,
            write: { path, data in writes += 1; files[path] = data; return true }
        )
        precondition(applied == .applied && writes == 2 && files[first] == desired && files[second] == desired)

        writes = 0
        let noOp = EagleSpringBoardFileBatch.run(
            changes: changes, maximumSize: 16, read: read,
            write: { _, _ in writes += 1; return true }
        )
        precondition(noOp == .alreadyDesired && writes == 0)

        files = [first: original, second: original]
        writes = 0
        let invalid = EagleSpringBoardFileBatch.run(
            changes: [changes[0], .init(path: second, desired: Data("X".utf8))],
            maximumSize: 16, read: read,
            write: { _, _ in writes += 1; return true }
        )
        precondition(invalid == .rejected(second) && writes == 0 && files[first] == original)

        files = [first: original, second: original]
        writes = 0
        let recovered = EagleSpringBoardFileBatch.run(
            changes: changes, maximumSize: 16, read: read,
            write: { path, data in
                writes += 1
                files[path] = writes == 2 ? Data("part".utf8) : data
                return true
            }
        )
        precondition(recovered == .recovered(second) && files[first] == original && files[second] == original)

        files = [first: original, second: original]
        writes = 0
        let uncertain = EagleSpringBoardFileBatch.run(
            changes: changes, maximumSize: 16, read: read,
            write: { path, data in
                writes += 1
                if writes == 2 { files[path] = Data("part".utf8); return true }
                if writes == 3 { return false }
                files[path] = data
                return true
            }
        )
        precondition(uncertain == .recoveryUnverified(second) && files[second] != original)

        files = [first: original, second: original]
        writes = 0
        let unacknowledged = EagleSpringBoardFileBatch.run(
            changes: [changes[0]], maximumSize: 16, read: read,
            write: { path, data in writes += 1; files[path] = data; return writes != 1 }
        )
        precondition(unacknowledged == .recovered(first) && files[first] == original)
        print("PASS: SpringBoard batch validation, readback, rollback and uncertainty")
    }
}
