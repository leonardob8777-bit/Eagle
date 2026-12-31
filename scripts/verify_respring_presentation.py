#!/usr/bin/env python3
"""Check the real reload UI presentation methods with a controlled fake clock.

No real scheduling, WebKit, embedded document, session, engine or restart is
used. The existing localization switch is exercised with its dictionary text.
"""
from pathlib import Path
import json
import re
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]


def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    cursor, depth = source.index("{", start) + 1, 1
    while depth:
        assert cursor < len(source), marker
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


def main() -> None:
    manager = (ROOT / "EagleSources/classes/EagleAccessManager.swift").read_text()
    request = declaration(manager, "func respring()")
    clear = declaration(manager, "func clearRespringPresentation()")
    for forbidden in ("prepareEngine", "remoteSessions", "teardown", "panic(", "reboot(", "loadHTML", "rcSafetyLocked"):
        assert forbidden not in request + clear, forbidden
    app = (ROOT / "EagleSources/EagleApp.swift").read_text()
    assert app.count("case .active:\n            mgr.clearRespringPresentation()") == 1
    localization = (ROOT / "EagleSources/EagleCore/Localization/EagleLocalization.swift").read_text()
    text_method = declaration(localization, "static func text(en: String, es: String)")
    message = "Wait for the current operation and return to Eagle."
    expected = {"english": message, "spanish": "Espera a que termine la operación y vuelve a Eagle."}
    for language, filename in (("chinese", "EagleChineseText.swift"), ("russian", "EagleRussianText.swift"), ("vietnamese", "EagleVietnameseText.swift")):
        source = (ROOT / "EagleSources/config" / filename).read_text()
        match = re.search(re.escape(json.dumps(message)) + r':\s*("(?:[^"\\]|\\.)*")', source)
        assert match, (filename, message)
        expected[language] = json.loads(match.group(1))
    hooks = "\n".join(
        f"static var {language}Text: (String) -> String = {{ _ in {json.dumps(expected[language], ensure_ascii=False)} }}"
        for language in ("chinese", "russian", "vietnamese")
    )
    code = PREFIX + "\n@MainActor enum EagleLocalization { static var language = EagleLanguage.english\n" + hooks + "\n" + text_method + "\n}\n"
    code += "\n@MainActor final class Host {\n"
    code += "var showrespring = false; private var respringPresentationID: UUID?\n"
    code += "var dsrunning = false, vfsrunning = false, sbxrunning = false, fileopinprogress = false\n"
    code += "#if !DISABLE_REMOTECALL\nvar rcrunning = false\n#endif\nvar rcSafetyLocked = false\n"
    code += "var presentationID: UUID? { respringPresentationID }\n" + request + "\n" + clear + "\n}\n"
    code += "\n@MainActor let expectedMessages: [EagleLanguage: String] = [\n" + ",\n".join(f".{key}: {json.dumps(value, ensure_ascii=False)}" for key, value in expected.items()) + "\n]\n"
    code += CHECKS
    with tempfile.TemporaryDirectory(prefix="eagle-reload-presentation-") as temporary:
        work = Path(temporary)
        source = work / "Checks.swift"
        source.write_text(code)
        for profile, flags in (("standard", []), ("without-remotecall", ["-D", "DISABLE_REMOTECALL"])):
            binary = work / profile
            subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
                            "-warnings-as-errors", "-parse-as-library", *flags, str(source), "-o", str(binary)], check=True, timeout=60)
            subprocess.run([str(binary)], check=True, timeout=15)
            print("PASS: presentation profile " + profile, flush=True)


PREFIX = r'''
import Foundation
enum EagleLanguage: CaseIterable { case english, spanish, chinese, russian, vietnamese }
enum EagleNoticeKind { case information }
@MainActor final class EagleNotifications {
    static let shared = EagleNotifications()
    var messages: [String] = []
    func show(title: String, message: String, kind: EagleNoticeKind) {
        precondition(title == "Eagle"); messages.append(message)
    }
}
@MainActor struct Instant {
    let value: Double
    static func now() -> Self { Self(value: DispatchQueue.main.now) }
    static func + (left: Self, right: Int) -> Self { Self(value: left.value + Double(right)) }
}
@MainActor final class ControlledQueue {
    struct Work { let deadline: Double; let action: @MainActor () -> Void }
    var now = 0.0
    var pending: [Work] = []
    func asyncAfter(deadline: Instant, execute action: @escaping @MainActor () -> Void) {
        pending.append(Work(deadline: deadline.value, action: action))
    }
    func reset() { now = 0; pending = [] }
    func advance(to time: Double) {
        precondition(time >= now)
        while let index = pending.indices.filter({ pending[$0].deadline <= time }).min(by: { pending[$0].deadline < pending[$1].deadline }) {
            let work = pending.remove(at: index); now = work.deadline; work.action()
        }
        now = time
    }
}
@MainActor enum DispatchQueue { static let main = ControlledQueue() }
'''

CHECKS = r'''
@main struct Checks {
    @MainActor static func main() {
        let clock = DispatchQueue.main
        let first = Host(); first.respring()
        let firstID = first.presentationID
        precondition(first.showrespring && firstID != nil && clock.pending.count == 1)
        for _ in 0..<100 { first.respring() }
        precondition(first.presentationID == firstID && clock.pending.count == 1)
        clock.advance(to: 1.99); precondition(first.showrespring)
        clock.advance(to: 2); precondition(!first.showrespring && first.presentationID == nil)

        clock.reset()
        let next = Host(); next.respring()
        let old = next.presentationID
        clock.advance(to: 0.75); next.clearRespringPresentation()
        precondition(!next.showrespring && next.presentationID == nil)
        next.respring(); let newer = next.presentationID
        precondition(newer != nil && newer != old && clock.pending.count == 2)
        clock.advance(to: 2); precondition(next.showrespring && next.presentationID == newer)
        clock.advance(to: 2.75); precondition(!next.showrespring && next.presentationID == nil)
        next.clearRespringPresentation(); next.clearRespringPresentation()
        precondition(!next.showrespring && next.presentationID == nil)

        clock.reset()
        var released: Host? = Host(); weak var weakHost = released
        released!.respring(); released = nil
        precondition(weakHost == nil, "A pending timer must not retain its manager")
        weakHost = nil
        clock.advance(to: 2); precondition(clock.pending.isEmpty)

        var flags: [ReferenceWritableKeyPath<Host, Bool>] = [\Host.dsrunning, \Host.vfsrunning, \Host.sbxrunning, \Host.fileopinprogress]
        #if !DISABLE_REMOTECALL
        flags.append(\Host.rcrunning)
        #endif
        for flag in flags {
            clock.reset(); EagleNotifications.shared.messages = []
            let busy = Host(); busy[keyPath: flag] = true; busy.respring()
            precondition(!busy.showrespring && busy.presentationID == nil && clock.pending.isEmpty)
            precondition(EagleNotifications.shared.messages == [expectedMessages[.english]!])
            busy[keyPath: flag] = false
            precondition(clock.pending.isEmpty, "A denied request must not queue an automatic retry")
            busy.respring(); precondition(busy.showrespring && clock.pending.count == 1)
            busy.clearRespringPresentation()
        }
        for language in EagleLanguage.allCases {
            clock.reset(); EagleNotifications.shared.messages = []; EagleLocalization.language = language
            let busy = Host(); busy.fileopinprogress = true; busy.respring()
            precondition(EagleNotifications.shared.messages == [expectedMessages[language]!])
            precondition(!busy.showrespring && busy.presentationID == nil && clock.pending.isEmpty)
        }
        clock.reset(); EagleLocalization.language = .english
        let recovery = Host(); recovery.rcSafetyLocked = true; recovery.respring()
        precondition(recovery.showrespring && recovery.presentationID != nil && clock.pending.count == 1,
                     "The safety-lock flag is not an extra reload admission condition")
        recovery.clearRespringPresentation(); clock.advance(to: 2)
        precondition(!recovery.showrespring && recovery.presentationID == nil)
        print("PASS: actual presentation functions; duplicate requests, controlled2s expiry, stale timers, foreground clear, weak lifetime, \(flags.count) available busy flags and five existing language messages")
        print("No engine, session, HTML, real scheduling, WebKit or device action executed")
    }
}
'''


if __name__ == "__main__":
    main()
