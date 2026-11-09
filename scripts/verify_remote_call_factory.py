#!/usr/bin/env python3
"""Test Eagle's RemoteCall creation, daemon wake and symbol-call adapter."""

from pathlib import Path
import subprocess
import tempfile


root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-remote-factory-qa-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(
        r'''
import Foundation

final class RemoteCall {
    let process: String
    let migbypass: Bool
    init?(process: String, useMigFilterBypass: Bool) {
        self.process = process
        self.migbypass = useMigFilterBypass
    }
    static func lastInitError() -> String? { "native error" }
    var destroyResult: Int32 = 0
    var destroyCount = 0
    func destroy() -> Int32 {
        destroyCount += 1
        return destroyResult
    }
    func doStable(
        withTimeout timeout: Int32,
        functionName: UnsafeMutablePointer<CChar>,
        functionPointer: UnsafeMutableRawPointer,
        args: UnsafeMutablePointer<UInt64>?,
        argCount: UInt
    ) -> UInt64 {
        require(timeout == 123, "Call timeout changed")
        require(String(cString: functionName) == "getpid", "Symbol name changed")
        require(argCount == 2 && args?[0] == 11 && args?[1] == 22, "Call arguments changed")
        return nativeCallResult
    }
}

var targetExists = true
var wakeCount = 0
var transferResult = true
var nativeCallResult: UInt64 = 45
func proc_find_by_name(_ process: UnsafePointer<CChar>) -> Int32 { targetExists ? 1 : 0 }
func wake_up_daemon(_ session: RemoteCall, _ serviceName: String, _ framework: String?) {
    wakeCount += 1
}
func transfer_krw_to_launchd() -> Bool { transferResult }

func require(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

let factory = EagleRemoteCallFactory()
let session = factory.make(process: "SpringBoard", migbypass: true)
require(session?.process == "SpringBoard" && session?.migbypass == true, "Session arguments changed")
require(factory.lastError() == "native error", "Native error lost")
factory.wakeIfNeeded(session: session!, serviceName: "service", framework: nil, process: "daemon")
require(wakeCount == 0, "Running daemon was woken")
targetExists = false
factory.wakeIfNeeded(session: session!, serviceName: "service", framework: nil, process: "daemon")
require(wakeCount == 1, "Missing daemon was not woken")
require(factory.transferKRWToLaunchd(), "Successful transfer changed")
transferResult = false
require(!factory.transferKRWToLaunchd(), "Failed transfer changed")
require(factory.destroy(nil) == 0, "Nil teardown must remain a success")
session!.destroyResult = 17
require(factory.destroy(session) == 17 && session!.destroyCount == 1,
        "Session teardown result changed")
require(factory.call(session: session!, name: "getpid", args: [11, 22], timeout: 123) == 45,
        "Native result changed")
nativeCallResult = 77
let explicitPointer = UnsafeMutableRawPointer(bitPattern: 1)!
require(factory.call(
    session: session!,
    name: "getpid",
    functionPointer: explicitPointer,
    args: [11, 22],
    timeout: 123
) == 77, "Explicit pointer result changed")
nativeCallResult = 0
require(factory.call(session: session!, name: "getpid", args: [11, 22], timeout: 123) == 0,
        "Native zero result must stay distinct from a missing symbol")
require(factory.call(session: session!, name: "eagle_missing_test_symbol_7426", args: [], timeout: 123) == nil,
        "Missing symbol was invoked")
print("PASS: RemoteCall factory, daemon wake, transfer, teardown and native call results")
'''
    )
    binary = work / "verify"
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5",
            str(root / "lara/EagleAdapters/Access/EagleRemoteCallFactory.swift"),
            str(main), "-o", str(binary),
        ],
        check=True,
    )
    subprocess.run([str(binary)], check=True)

remote_view = (root / "lara/views/tweaks/RemoteView.swift").read_text()
for forbidden in (
    "RemoteCall(process:",
    "proc.doStable(",
    "proc.destroy()",
):
    if forbidden in remote_view:
        raise SystemExit(f"RemoteView bypasses EagleRemoteCallFactory: {forbidden}")
print("PASS: RemoteView routes creation, invocation and teardown through the adapter")
