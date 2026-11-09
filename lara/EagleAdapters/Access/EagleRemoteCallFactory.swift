import Foundation
import Darwin

#if !DISABLE_REMOTECALL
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

    /// Resolve and invoke a symbol through the existing verified session.
    /// A nil result means that the symbol was unavailable; a native zero
    /// return remains a successful invocation with a zero value.
    func call(
        session: RemoteCall,
        name: String,
        args: [UInt64],
        timeout: Int32
    ) -> UInt64? {
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2)
        guard let pointer = dlsym(defaultHandle, name) else { return nil }
        return call(
            session: session,
            name: name,
            functionPointer: pointer,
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
