import Combine
import Foundation

/// File-manager access and readiness supplied by the current app engine.
final class EagleFileManagerAccess: ObservableObject {
    static let live = legacy(manager: EagleAccessManager.shared)

    let objectWillChange: ObservableObjectPublisher
    private let sandboxReady: () -> Bool
    private let vfsReady: () -> Bool
    private let listDirectory: (String) -> [(name: String, isDir: Bool)]?
    private let readFile: (String, Int) -> Data?
    private let writeData: (String, Data) -> Bool
    private let writeLocalFile: (String, String) -> Bool

    var isSandboxReady: Bool { sandboxReady() }
    var isVFSReady: Bool { vfsReady() }

    init(
        objectWillChange: ObservableObjectPublisher,
        sandboxReady: @escaping () -> Bool,
        vfsReady: @escaping () -> Bool,
        listDirectory: @escaping (String) -> [(name: String, isDir: Bool)]?,
        readFile: @escaping (String, Int) -> Data?,
        writeData: @escaping (String, Data) -> Bool,
        writeLocalFile: @escaping (String, String) -> Bool
    ) {
        self.objectWillChange = objectWillChange
        self.sandboxReady = sandboxReady
        self.vfsReady = vfsReady
        self.listDirectory = listDirectory
        self.readFile = readFile
        self.writeData = writeData
        self.writeLocalFile = writeLocalFile
    }

    func list(at path: String) -> [(name: String, isDir: Bool)]? { listDirectory(path) }
    func read(at path: String, maximumSize: Int) -> Data? { readFile(path, maximumSize) }
    func overwrite(at path: String, data: Data) -> Bool { writeData(path, data) }
    func overwrite(at path: String, from source: String) -> Bool { writeLocalFile(path, source) }

    static func legacy(manager: EagleAccessManager) -> EagleFileManagerAccess {
        EagleFileManagerAccess(
            objectWillChange: manager.objectWillChange,
            sandboxReady: { manager.sbxready },
            vfsReady: { manager.vfsready },
            listDirectory: { manager.vfslistdir(path: $0) },
            readFile: { manager.vfsread(path: $0, maxSize: $1) },
            writeData: { manager.vfsoverwritewithdata(target: $0, data: $1) },
            writeLocalFile: { manager.vfsoverwritefromlocalpath(target: $0, source: $1) }
        )
    }
}
