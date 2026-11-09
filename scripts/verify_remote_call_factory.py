#!/usr/bin/env python3
"""Test Eagle's native RemoteCall creation and daemon wake adapter."""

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
}

var targetExists = true
var wakeCount = 0
var transferResult = true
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
print("PASS: RemoteCall factory, daemon wake and transfer results")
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
