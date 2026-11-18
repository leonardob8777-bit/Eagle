#!/usr/bin/env python3
"""Test the production RemoteCall validator with controlled session states."""

from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile


root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-remote-validator-qa-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(
        r'''
import Foundation

var livePID: Int32 = 42
func find_process_pid(_ process: UnsafePointer<CChar>) -> Int32 { livePID }

final class RemoteCall {
    var isHealthy = true
    var lastError: String?
    var lastCallTimedOut = false
    var pid: Int32 = 42
}

func require(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

let validator = EagleRemoteCallSessionValidator()
require(validator.issue(nil, process: "SpringBoard") == "missing SpringBoard RemoteCall object", "Missing session admitted")

let session = RemoteCall()
session.isHealthy = false
session.lastError = "native failure"
require(validator.issue(session, process: "SpringBoard") == "native failure", "Native error lost")
session.lastError = nil
require(validator.issue(session, process: "SpringBoard") == "SpringBoard RemoteCall is unhealthy", "Unhealthy session admitted")

session.isHealthy = true
session.lastCallTimedOut = true
require(validator.issue(session, process: "SpringBoard") == "SpringBoard RemoteCall timed out", "Timeout admitted")
session.lastCallTimedOut = false
session.pid = 0
require(validator.issue(session, process: "SpringBoard") == "SpringBoard RemoteCall has no verified pid", "Missing pid admitted")
session.pid = 42
livePID = 0
require(validator.issue(session, process: "SpringBoard") == "SpringBoard is not running", "Absent target admitted")
livePID = 43
require(validator.issue(session, process: "SpringBoard") == "SpringBoard pid changed from 42 to 43", "Replaced process admitted")
livePID = 42
require(validator.issue(session, process: "SpringBoard") == nil, "Healthy matching session rejected")
print("PASS: RemoteCall session health, timeout and live PID validation")
'''
    )
    binary = work / "verify"
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5",
            str(root / app_source_path("EagleAdapters/Access/EagleRemoteCallSessionValidator.swift")),
            str(main), "-o", str(binary),
        ],
        check=True,
    )
    subprocess.run([str(binary)], check=True)
