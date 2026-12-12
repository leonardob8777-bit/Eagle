#!/usr/bin/env python3
"""Verify the token adapter's native result and ownership handling."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-sandbox-token-qa-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(
        r'''
import Darwin
import Foundation

var address: UInt64 = 0
var freed = 0
var elevated = 0

func sbx_gettoken(_ pid: Int32) -> UInt64 { address }
func sbx_copytoken(_ pid: Int32) -> UnsafeMutablePointer<CChar>? { strdup("copied-token") }
func sbx_issue_token(_ extensionClass: String, _ path: String) -> UnsafeMutablePointer<CChar>? {
    guard extensionClass == "class" && path == "/target" else { return nil }
    return strdup("issued-token")
}
func sbx_freestr(_ value: UnsafeMutablePointer<CChar>) {
    freed += 1
    free(value)
}
func sbx_elevate() -> Int32 { elevated += 1; return 0 }

func require(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

let tokens: any EagleSandboxTokenAccess = EagleDarkSwordSandboxTokens()
require(tokens.tokenAddress(pid: 7) == nil, "Zero address must remain unavailable")
address = 0x1234
require(tokens.tokenAddress(pid: 7) == 0x1234, "Nonzero address was lost")
require(tokens.copyToken(pid: 7) == "copied-token", "Copied token differs")
require(tokens.issueToken(extensionClass: "class", path: "/target") == "issued-token", "Issued token differs")
require(tokens.issueToken(extensionClass: "class", path: "/wrong") == nil, "Failed issue must remain nil")
require(freed == 2, "Native token strings were not freed exactly once")
tokens.elevate()
require(elevated == 1, "Elevation call was not forwarded")
print("PASS: sandbox token adapter results and native string ownership")
'''
    )
    binary = work / "verify"
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5",
            str(root / app_source_path("EagleCore/Access/EagleSandboxTokenAccess.swift")),
            str(root / app_source_path("EagleAdapters/Access/EagleDarkSwordSandboxTokens.swift")),
            str(main), "-o", str(binary),
        ],
        check=True,
    )
    subprocess.run([str(binary)], check=True)
