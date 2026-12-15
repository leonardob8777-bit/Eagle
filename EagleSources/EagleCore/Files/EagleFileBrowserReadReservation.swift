/// Native Prepare generation captured before a file-browser action starts.
/// The callbacks are injected by the access layer; Core retains no engine.
nonisolated struct EagleFileBrowserReadReservation: Sendable {
    let generation: UInt64
    let begin: @Sendable (UInt64) -> Bool
    let end: @Sendable () -> Void
}
