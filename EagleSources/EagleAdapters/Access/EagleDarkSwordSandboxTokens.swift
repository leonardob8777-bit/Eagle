import Foundation

nonisolated struct EagleDarkSwordSandboxTokens: EagleSandboxTokenAccess {
    func tokenAddress(pid: Int32) -> UInt64? {
        let address = sbx_gettoken(pid)
        return address == 0 ? nil : address
    }

    func copyToken(pid: Int32) -> String? {
        guard let value = sbx_copytoken(pid) else { return nil }
        defer { sbx_freestr(value) }
        return String(cString: value)
    }

    func issueToken(extensionClass: String, path: String) -> String? {
        guard let value = sbx_issue_token(extensionClass, path) else { return nil }
        defer { sbx_freestr(value) }
        return String(cString: value)
    }

    func elevate() {
        _ = sbx_elevate()
    }
}
