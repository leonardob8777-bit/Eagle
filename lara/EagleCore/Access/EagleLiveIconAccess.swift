import Foundation

/// Callers own session verification, admission and serialized native execution.
nonisolated protocol EagleLiveIconAccess<Session>: Sendable {
    associatedtype Session

    func currentSpringBoardPID() -> Int32
    func sessionPID(session: Session) -> Int32
    func hasExtraThread(session: Session) -> Bool
    func isHealthy(session: Session) -> Bool
    func didTimeOut(session: Session) -> Bool
    func lastError(session: Session) -> String?
    func applyShape(session: Session, shape: Int32) -> Int
    func applyTheme(session: Session, paths: [String: String], shape: Int32) -> Int
}
