#!/usr/bin/env python3
"""Verify Marketplace daemon effect forwarding."""

from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile


root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-marketplace-effects-qa-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(
        r'''
final class RemoteCall {}

var overwriteSession: RemoteCall?
var countrySession: RemoteCall?

func euenabler_overwrite_eligibility(_ session: RemoteCall) -> Int32 {
    overwriteSession = session
    return 23
}

func euenabler_override_country_code(
    _ session: RemoteCall,
    _ callback: @escaping (Double) -> Void
) {
    countrySession = session
    callback(.nan)
    callback(.infinity)
    callback(-.infinity)
    callback(-0.25)
    callback(0.625)
    callback(1.25)
}

func require(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

let session = RemoteCall()
let effects = EagleRemoteMarketplaceEffects()
require(effects.overwriteEligibility(session: session) == 23, "Eligibility result changed")
require(overwriteSession === session, "Eligibility session changed")
var progress: [Double] = []
effects.overrideCountryCode(session: session) { progress.append($0) }
require(countrySession === session, "Country session changed")
require(progress == [0, 0.625, 1], "Progress callback was not bounded or changed valid input")
for value in progress {
    require(value.isFinite && (0...1).contains(value), "Unsafe progress reached the UI")
    _ = Int(value * 100)
}
print("PASS: Marketplace daemon sessions and finite UI-safe progress")
'''
    )
    binary = work / "verify"
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5",
            str(root / app_source_path("EagleAdapters/Access/EagleRemoteMarketplaceEffects.swift")),
            str(main), "-o", str(binary),
        ],
        check=True,
    )
    subprocess.run([str(binary)], check=True)

remote_view = (root / app_source_path("views/tweaks/RemoteView.swift")).read_text()
for forbidden in (
    "euenabler_overwrite_eligibility(proc)",
    "euenabler_override_country_code(proc)",
):
    if forbidden in remote_view:
        raise SystemExit(f"RemoteView bypasses Marketplace effect adapter: {forbidden}")
print("PASS: RemoteView routes Marketplace daemon effects through the adapter")
