import Foundation

func require(_ condition: Bool, _ message: String) {
    if !condition {
        print("FAIL: \(message)")
        exit(1)
    }
}

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let step = CommandLine.arguments[2]
let journal = EagleStylePasscodeMutationJournal(directory: directory)
let first = directory.appendingPathComponent("other-2-0--dark.png")
let second = directory.appendingPathComponent("other-2-1--dark.png")
let prior = Data("prior image".utf8)
let changed = Data("changed image".utf8)

switch step {
case "active":
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    require(try journal.load() == .absent, "new journal was not absent")
    let missing = EagleStylePasscodeMutationJournal(
        directory: directory.appendingPathComponent("missing", isDirectory: true)
    )
    var refused = false
    do { try missing.markActive() } catch { refused = true }
    require(refused, "missing directory was accepted for a mutation")
    let redirected = directory.appendingPathComponent("redirected", isDirectory: true)
    try FileManager.default.createSymbolicLink(at: redirected, withDestinationURL: directory)
    refused = false
    do {
        try EagleStylePasscodeMutationJournal(directory: redirected).markActive()
    } catch { refused = true }
    require(refused, "symbolic recovery directory was accepted")
    try journal.markActive()
    require(try journal.load() == .active, "active record did not read back")
    print("PASS: active record published and read back")
case "reopen-active":
    require(try journal.load() == .active, "active record was lost after process exit")
    try prior.write(to: first)
    try prior.write(to: second)
    try journal.markReleased(originals: [
        .init(path: first.path, data: prior),
        .init(path: second.path, data: prior)
    ])
    guard case .released(let entries) = try journal.load() else {
        fatalError("released record did not read back")
    }
    require(entries.count == 2, "released record lost a target")
    print("PASS: reopened active and released two verified target hashes")
case "reopen-released":
    guard case .released(let entries) = try journal.load() else {
        fatalError("released record was lost after process exit")
    }
    require(journal.matchesReleased(entries, read: { path, _ in
        try? Data(contentsOf: URL(fileURLWithPath: path))
    }), "released state did not match unchanged files")
    try changed.write(to: second)
    require(!journal.matchesReleased(entries, read: { path, _ in
        try? Data(contentsOf: URL(fileURLWithPath: path))
    }), "released state accepted a changed target")
    try journal.markActive()
    require(try journal.load() == .active, "new Styles mutation did not reactivate")
    print("PASS: changed target detected and later Styles mutation reactivated")
case "corrupt":
    try Data("broken".utf8).write(
        to: directory.appendingPathComponent("PasscodeMutationState.json")
    )
    var refused = false
    do { try journal.markActive() } catch { refused = true }
    require(refused, "corrupt record was overwritten")
    print("PASS: corrupt record blocks another publication")
case "symlink":
    let marker = directory.appendingPathComponent("PasscodeMutationState.json")
    try FileManager.default.removeItem(at: marker)
    try FileManager.default.createSymbolicLink(
        at: marker, withDestinationURL: directory.appendingPathComponent("other-2-0--dark.png")
    )
    var refused = false
    do { try journal.markActive() } catch { refused = true }
    require(refused, "symlink record was followed or overwritten")
    print("PASS: symbolic record blocks another publication")
default:
    fatalError("unknown step")
}
