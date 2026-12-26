import Foundation

@main
private enum VerifyTerminusRemoteJournal {
    static func main() {
        precondition(CommandLine.arguments.count == 2)
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let profile = EagleTerminusProfile.iPhone12_8_24B156

        precondition(!EagleTerminusAttemptJournal.hasUnfinishedCurrentBoot(
            at: directory, kind: .remote
        ))
        guard let remoteID = EagleTerminusAttemptJournal.begin(
            profile: profile, at: directory, kind: .remote
        ) else { fatalError("Remote checkpoint unavailable") }
        precondition(EagleTerminusAttemptJournal.hasUnfinishedCurrentBoot(
            at: directory, kind: .remote
        ))
        precondition(!EagleTerminusAttemptJournal.hasUnfinishedCurrentBoot(
            at: directory
        ))

        guard let kernelID = EagleTerminusAttemptJournal.begin(
            profile: profile, at: directory
        ) else { fatalError("Nested KRW checkpoint unavailable") }
        EagleTerminusAttemptJournal.mark(
            remoteID, stage: "remote-proof-running", at: directory, kind: .remote
        )
        let remoteSummary = EagleTerminusAttemptJournal.latestSummary(
            at: directory, kind: .remote
        ) ?? ""
        precondition(remoteSummary.contains("stage: remote-proof-running"))
        precondition(remoteSummary.contains("unfinished"))
        precondition(EagleTerminusAttemptJournal.hasUnfinishedCurrentBoot(
            at: directory
        ))

        EagleTerminusAttemptJournal.finish(
            kernelID, outcome: "session-closed", detail: nil, at: directory
        )
        precondition(!EagleTerminusAttemptJournal.hasUnfinishedCurrentBoot(
            at: directory
        ))
        precondition(EagleTerminusAttemptJournal.hasUnfinishedCurrentBoot(
            at: directory, kind: .remote
        ))
        EagleTerminusAttemptJournal.finish(
            remoteID, outcome: "proof-failed-and-closed", detail: "stage=zero-read",
            at: directory, kind: .remote
        )
        precondition(!EagleTerminusAttemptJournal.hasUnfinishedCurrentBoot(
            at: directory, kind: .remote
        ))
        precondition(EagleTerminusAttemptJournal.latestSummary(
            at: directory, kind: .remote
        )?.contains("proof-failed-and-closed") == true)
        print("PASS: remote stages and nested KRW checkpoints remain independent")
    }
}
