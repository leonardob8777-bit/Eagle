import Foundation

/// Callers own session verification, admission and serialized native execution.
nonisolated protocol EagleLiveIconAccess<Session>: Sendable {
    associatedtype Session

    func currentSpringBoardPID() -> Int32
    func applyShape(session: Session, shape: Int32) -> Int
    func applyTheme(session: Session, paths: [String: String], shape: Int32) -> Int
}
