import Foundation

@main
private enum VerifyTerminusAttemptJournal {
    static func main() {
        precondition(CommandLine.arguments.count >= 3)
        let mode = CommandLine.arguments[1]
        let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)

        switch mode {
        case "begin":
            precondition(EagleTerminusAttemptJournal.latestSummary(at: directory) == nil)
            precondition(!EagleTerminusAttemptJournal.hasUnfinishedCurrentBoot(at: directory))
            guard let id = EagleTerminusAttemptJournal.begin(
                profile: .iPhone12_8_24B156, at: directory
            ) else { fatalError("Could not persist a pre-entry checkpoint") }
            precondition(EagleTerminusAttemptJournal.hasUnfinishedCurrentBoot(at: directory))
            print(id)

        case "interrupted":
            guard let summary = EagleTerminusAttemptJournal.latestSummary(at: directory) else {
                fatalError("An unfinished attempt disappeared after process exit")
            }
            precondition(summary.contains("iPhone12,8 / 24B156"))
            precondition(summary.contains("unfinished"))
            precondition(summary.contains("cleanup unconfirmed") ||
                         summary.contains("boot comparison unavailable"))
            precondition(!summary.contains("iPhone19,2"))
            precondition(EagleTerminusAttemptJournal.hasUnfinishedCurrentBoot(at: directory))

        case "finish":
            precondition(CommandLine.arguments.count == 4)
            let id = CommandLine.arguments[3]
            EagleTerminusAttemptJournal.finish(
                "wrong-id", outcome: "verified", detail: nil, at: directory
            )
            precondition(EagleTerminusAttemptJournal.latestSummary(at: directory)?
                .contains("unfinished") == true)
            EagleTerminusAttemptJournal.finish(
                id, outcome: "verified", detail: "read/write/restore and cleanup passed",
                at: directory
            )
            let summary = EagleTerminusAttemptJournal.latestSummary(at: directory) ?? ""
            precondition(summary.contains("iPhone12,8 / 24B156"))
            precondition(summary.contains("outcome: verified"))
            precondition(summary.contains("read/write/restore and cleanup passed"))
            precondition(!EagleTerminusAttemptJournal.hasUnfinishedCurrentBoot(at: directory))

        case "next":
            guard EagleTerminusAttemptJournal.begin(
                profile: .iPhone19_2_24A446, at: directory
            ) != nil else { fatalError("Second exact profile was not recorded") }
            let summary = EagleTerminusAttemptJournal.latestSummary(at: directory) ?? ""
            precondition(summary.contains("iPhone19,2 / 24A446"))
            precondition(summary.contains("iPhone12,8 / 24B156"))
            precondition(summary.contains("outcome: verified"))
            precondition(summary.contains("unfinished"))
            precondition(EagleTerminusAttemptJournal.hasUnfinishedCurrentBoot(at: directory))
            print("PASS: persisted interrupted attempt, exact profile and retained history")

        default:
            fatalError("Unknown phase")
        }
    }
}
