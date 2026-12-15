import Foundation

@main
struct TendiesEntryLimitFixture {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else { fatalError("Missing fixture packages") }
        let accepted = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let rejected = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))

        do {
            _ = try EagleTendiesPackage.withDescriptors(
                data: accepted, maximumDescriptorsPerInstall: 1, log: { _ in }
            ) { _ in () }
            fatalError("4096 directory records unexpectedly contained a descriptor")
        } catch EagleTendiesPackageError.noDescriptors {
            print("PASS: 4096 entries accepted and extracted before descriptor validation")
        }

        do {
            _ = try EagleTendiesPackage.withDescriptors(
                data: rejected, maximumDescriptorsPerInstall: 1,
                log: { message in
                    if message.contains("unsafe-sentinel") {
                        fatalError("Extraction began before the ZIP entry-count check")
                    }
                }
            ) { _ in () }
            fatalError("4097 records unexpectedly accepted")
        } catch ZipError.corruptArchive(let message) where message == "ZIP entry count exceeds the import limit" {
            print("PASS: 4097 entries rejected by the ZIP reader before extraction")
        }
    }
}
