import Foundation
import Darwin

#if !DISABLE_REMOTECALL
nonisolated struct EagleRemoteCallTarget {
    fileprivate let name: String
    fileprivate let functionPointer: UnsafeMutableRawPointer
}

/// Transitional native transport adapter. Lifecycle ordering and safety
/// locking remain in the manager until their state can move together.
nonisolated struct EagleRemoteCallFactory {
    func make(process: String, migbypass: Bool) -> RemoteCall? {
        RemoteCall(process: process, useMigFilterBypass: migbypass)
    }

    func lastError() -> String? {
        RemoteCall.lastInitError()
    }

    func wakeIfNeeded(
        session: RemoteCall,
        serviceName: String,
        framework: String?,
        process: String
    ) {
        if process.withCString({ proc_find_by_name($0) == 0 }) {
            wake_up_daemon(session, serviceName, framework)
            sleep(1)
        }
    }

    func transferKRWToLaunchd() -> Bool {
        transfer_krw_to_launchd()
    }

    func destroy(_ session: RemoteCall?) -> Int32 {
        session?.destroy() ?? 0
    }

    /// Resolve either a symbol or the existing 0x-address syntax without
    /// exposing dlsym or raw pointers to presentation code.
    func resolve(nameOrAddress value: String) -> EagleRemoteCallTarget? {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let pointer: UnsafeMutableRawPointer?
        if name.lowercased().hasPrefix("0x") {
            guard let address = UInt64(name.dropFirst(2), radix: 16),
                  address <= UInt64(UInt.max) else { return nil }
            pointer = UnsafeMutableRawPointer(bitPattern: UInt(address))
        } else {
            let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2)
            pointer = dlsym(defaultHandle, name)
        }
        guard let pointer else { return nil }
        return EagleRemoteCallTarget(name: name, functionPointer: pointer)
    }

    /// Resolve and invoke a symbol through the existing verified session.
    /// A nil result means that the symbol was unavailable; a native zero
    /// return remains a successful invocation with a zero value.
    func call(
        session: RemoteCall,
        name: String,
        args: [UInt64],
        timeout: Int32
    ) -> UInt64? {
        guard let target = resolve(nameOrAddress: name) else { return nil }
        return call(session: session, target: target, args: args, timeout: timeout)
    }

    func call(
        session: RemoteCall,
        target: EagleRemoteCallTarget,
        args: [UInt64],
        timeout: Int32
    ) -> UInt64 {
        return call(
            session: session,
            name: target.name,
            functionPointer: target.functionPointer,
            args: args,
            timeout: timeout
        )
    }

    /// Invoke an already resolved pointer. This keeps raw RemoteCall buffer
    /// handling out of presentation code while preserving address-based tools.
    func call(
        session: RemoteCall,
        name: String,
        functionPointer: UnsafeMutableRawPointer,
        args: [UInt64],
        timeout: Int32
    ) -> UInt64 {
        var argsCopy = args
        return name.withCString { cName in
            UInt64(argsCopy.withUnsafeMutableBufferPointer { buffer in
                session.doStable(
                    withTimeout: timeout,
                    functionName: UnsafeMutablePointer(mutating: cName),
                    functionPointer: functionPointer,
                    args: buffer.baseAddress,
                    argCount: UInt(args.count)
                )
            })
        }
    }
}
#endif
