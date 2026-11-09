import Foundation

nonisolated protocol EagleSandboxTokenAccess: Sendable {
    func tokenAddress(pid: Int32) -> UInt64?
    func copyToken(pid: Int32) -> String?
    func issueToken(extensionClass: String, path: String) -> String?
    func elevate()
}
