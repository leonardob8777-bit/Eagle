import Foundation

@main
enum PasscodeArchiveFixture {
    static func bytes(_ path: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: path))
    }

    static func expectLimit(_ data: Data) {
        do {
            _ = try Engine.images(from: data)
            fatalError("Unsafe package passed the passcode import limit")
        } catch CompleteStyleEngineError.passcodePackageTooLarge {
        } catch {
            fatalError("Wrong passcode limit error: \(error)")
        }
    }

    static func main() throws {
        precondition(CommandLine.arguments.count == 6)
        let valid = try Engine.images(from: bytes(CommandLine.arguments[1]))
        precondition(valid.count == 10 && valid["5"] == Data("digit-5".utf8))
        let atLimit = try Engine.images(from: bytes(CommandLine.arguments[2]))
        precondition(atLimit == valid, "4096 harmless records changed the ten digits")
        expectLimit(try bytes(CommandLine.arguments[3]))
        expectLimit(try bytes(CommandLine.arguments[4]))
        expectLimit(try bytes(CommandLine.arguments[5]))
        do {
            _ = try Engine.images(from: Data("not a ZIP".utf8))
            fatalError("Malformed ZIP unexpectedly accepted")
        } catch ZipError.corruptArchive {
        }
        print("PASS: 10 digits and 4096 records preserved; 4097 records, >8 MiB image and >128 MiB expansion rejected before extraction")
    }
}
