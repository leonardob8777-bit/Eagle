#!/usr/bin/env python3
"""Verify application-process RemoteCall effect forwarding."""

from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile


root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-application-effects-qa-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(
        r'''
final class RemoteCall {}
var receivedSession: RemoteCall?
func youtube_tweak(_ session: RemoteCall?) { receivedSession = session }
func require(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

let session = RemoteCall()
let effects = EagleRemoteApplicationEffects()
effects.applyYouTubeTweaks(session: session)
require(receivedSession === session, "YouTube session changed")
effects.applyYouTubeTweaks(session: nil)
require(receivedSession == nil, "Nil YouTube session changed")
print("PASS: application-process effect session forwarding is preserved")
'''
    )
    binary = work / "verify"
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5",
            str(root / app_source_path("EagleAdapters/Access/EagleRemoteApplicationEffects.swift")),
            str(main), "-o", str(binary),
        ],
        check=True,
    )
    subprocess.run([str(binary)], check=True)

remote_view = (root / app_source_path("views/tweaks/RemoteView.swift")).read_text()
if "youtube_tweak(mgr." in remote_view:
    raise SystemExit("RemoteView bypasses application effect adapter")
native = (root / app_source_path("kexploit/pe/rc.m")).read_text()
header = (root / app_source_path("kexploit/pe/rc.h")).read_text()
entry = native[native.index("void youtube_tweak(RemoteCall *proc) {") :]
assert "if (!proc)" in entry[:entry.index('remote_getClass(proc, "NSObject")')]
assert "void youtube_tweak(RemoteCall * _Nullable proc);" in header
print("PASS: RemoteView routes the YouTube operation through the adapter")
